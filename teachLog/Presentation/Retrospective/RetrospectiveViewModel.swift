import Foundation
import Observation

@MainActor @Observable final class RetrospectiveViewModel: Identifiable {
    let id = UUID()
    let contexts: [TeachingContext]
    var contextID: UUID?
    var selectedStart = Date().addingTimeInterval(-3600)
    private(set) var timeZoneID = TimeZone.current.identifier
    var occurrence = -1
    var minutes = "30"
    private(set) var draft: RetrospectiveDraft?
    private(set) var busy = false
    private(set) var didSave = false
    private(set) var error: String?
    var picker: ActivityPickerModel?
    var onAuthenticationLost: (() -> Void)?
    private var editingLast = false
    private let service: any RetrospectiveRecording
    private let factory: (UUID) -> ActivityPickerModel
    private var enabled = true
    init(contexts: [TeachingContext], service: any RetrospectiveRecording, factory: @escaping (UUID) -> ActivityPickerModel) {
        self.contexts = contexts; self.service = service; self.factory = factory; contextID = contexts.first?.id
    }
    func deactivate() { enabled = false; draft = nil; picker = nil; error = nil }
    func load() async {
        guard enabled else { return }
        busy = true; defer { busy = false }
        do {
            let value = try await service.load()
            guard enabled else { return }
            draft = value
            if let value {
                contextID = value.context.id; timeZoneID = value.timeZoneID
                selectedStart = value.startedAt
            }
        } catch { handle(error) }
    }
    func selectActivity(editLast: Bool) {
        guard enabled, !busy, let contextID else { return }
        editingLast = editLast; picker = factory(contextID)
    }
    func select(_ activity: ActivityDefinition) async -> String? {
        guard enabled, !busy else { return "El registro no está disponible." }
        busy = true; defer { busy = false }
        do {
            guard let duration = Double(minutes.replacingOccurrences(of: ",", with: ".")), duration.isFinite, duration > 0 else { throw RetrospectiveError.invalidDuration }
            let context = try contexts.first(where: { $0.id == contextID }).unwrapContext()
            guard activity.teachingContextId == context.id else { throw LiveSessionError.invalidSelection }
            var candidate: RetrospectiveDraft
            if let draft { candidate = draft }
            else {
                timeZoneID = TimeZone.current.identifier
                let components = civilComponents(from: selectedStart)
                let date = try CivilTimeResolver.resolve(day: AcademicDate(components.day), time: components.time, timeZoneID: timeZoneID,
                                                        laterOccurrence: occurrence < 0 ? nil : occurrence == 1)
                candidate = try RetrospectiveDraft(context: context, timeZoneID: timeZoneID, startedAt: date)
            }
            let reference = ActivityReference(id: activity.id, name: activity.name)
            if editingLast { try candidate.editLast(activity: reference, duration: duration * 60) }
            else { try candidate.append(activity: reference, duration: duration * 60) }
            try await service.save(candidate)
            guard enabled else { return "El registro no está disponible." }
            draft = candidate; error = nil; return nil
        } catch { handle(error); return message(error) }
    }
    func removeLast() async {
        guard enabled, !busy, var candidate = draft else { return }
        busy = true; defer { busy = false }
        do {
            candidate.removeLast()
            if candidate.periods.isEmpty { try await service.discard(candidate) }
            else { try await service.save(candidate) }
            if enabled { draft = candidate.periods.isEmpty ? nil : candidate; error = nil }
        } catch { handle(error) }
    }
    func save() async {
        guard enabled, !busy, !didSave, let draft else { return }
        busy = true; defer { busy = false }
        do { try await service.prepare(draft); if enabled { didSave = true } }
        catch { handle(error) }
    }
    func discard() async {
        guard enabled, !busy, let draft else { return }
        busy = true; defer { busy = false }
        do {
            try await service.discard(draft)
            if enabled {
                self.draft = nil
                timeZoneID = TimeZone.current.identifier
                selectedStart = Date().addingTimeInterval(-3600)
                error = nil
            }
        }
        catch { handle(error) }
    }
    private func civilComponents(from date: Date) -> (day: String, time: String) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: timeZoneID)
        formatter.dateFormat = "yyyy-MM-dd"
        let day = formatter.string(from: date)
        formatter.dateFormat = "HH:mm"
        return (day, formatter.string(from: date))
    }
    private func handle(_ value: Error) {
        guard enabled else { return }
        if value is AuthenticationError || (value as? HTTPError) == .status(401) { deactivate(); onAuthenticationLost?() }
        else { error = message(value) }
    }
    private func message(_ value: Error) -> String {
        switch value {
        case SessionConflictError.conflictingSessions(let sessions): return sessionConflictMessage(sessions, timeZoneID: timeZoneID)
        case TrackingError.batchTooLarge: return "El registro admite hasta 48 actividades. El borrador se conserva."
        case CivilTimeError.ambiguousTime: return "Esa hora ocurre dos veces. Elige la primera o segunda ocurrencia."
        case CivilTimeError.nonexistentTime: return "Esa hora no existe por el cambio de horario. Selecciona otra."
        case CivilTimeError.invalidTime: return "Revisa la fecha y la hora seleccionadas."
        case RetrospectiveError.invalidDuration: return "Introduce una duración positiva en minutos."
        case RetrospectiveError.outsideAcademicPeriod: return "El bloque debe estar dentro del periodo académico."
        default: return sessionEditMessage(value)
        }
    }
}
private extension Optional where Wrapped == TeachingContext {
    func unwrapContext() throws -> TeachingContext {
        guard let self else { throw LiveSessionError.invalidSelection }; return self
    }
}

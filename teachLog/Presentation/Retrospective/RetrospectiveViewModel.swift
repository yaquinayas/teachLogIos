import Foundation
import Observation

@MainActor @Observable final class RetrospectiveViewModel: Identifiable {
    let id = UUID()
    let contexts: [TeachingContext]
    var contextID: UUID?
    var selectedStart = Date().addingTimeInterval(-3600)
    private(set) var timeZoneID = TimeZone.current.identifier
    private(set) var isBuilding = false
    private(set) var hasPendingCard = true
    var minutes = ""
    private(set) var selectedActivity: ActivityReference?
    private(set) var draft: RetrospectiveDraft?
    private(set) var busy = false
    private(set) var didSave = false
    private(set) var error: String?
    var picker: ActivityPickerModel?
    var onAuthenticationLost: (() -> Void)?
    private var baseDraft: RetrospectiveDraft?
    private let service: any RetrospectiveRecording
    private let factory: (UUID) -> ActivityPickerModel
    private var enabled = true
    @ObservationIgnored private var minutesSaveTask: Task<Void, Never>?

    init(contexts: [TeachingContext], service: any RetrospectiveRecording, factory: @escaping (UUID) -> ActivityPickerModel) {
        self.contexts = contexts; self.service = service; self.factory = factory; contextID = contexts.first?.id
    }

    var currentCardIndex: Int { (draft?.periods.count ?? 0) + (hasPendingCard ? 1 : 0) }
    var currentStartedAt: Date? { hasPendingCard ? (draft?.endedAt ?? baseDraft?.startedAt) : draft?.periods.last?.startedAt }
    var currentEndedAt: Date? {
        guard let start = currentStartedAt, let duration = parsedDuration else { return nil }
        return start.addingTimeInterval(duration)
    }
    var canContinue: Bool { enabled && !busy && contextID != nil && selectedStart <= Date() }
    var canAddAnother: Bool { !hasPendingCard && selectedActivity != nil && parsedDuration != nil }
    var canSave: Bool { !busy && !hasPendingCard && draft?.periods.isEmpty == false }
    var canRemoveLast: Bool { currentCardIndex > 1 }

    func deactivate() {
        minutesSaveTask?.cancel()
        enabled = false; draft = nil; baseDraft = nil; picker = nil; error = nil
    }

    func load() async {
        guard enabled else { return }
        busy = true; defer { busy = false }
        do {
            let value = try await service.load()
            guard enabled else { return }
            draft = value
            if let value {
                baseDraft = try RetrospectiveDraft(id: value.id, context: value.context,
                                                   timeZoneID: value.timeZoneID, startedAt: value.startedAt)
                contextID = value.context.id; timeZoneID = value.timeZoneID; selectedStart = value.startedAt
                restoreCurrentFromLastPeriod(); hasPendingCard = value.periods.isEmpty; isBuilding = true
            }
        } catch { handle(error) }
    }

    func continueToActivities() {
        guard canContinue, let context = contexts.first(where: { $0.id == contextID }) else { return }
        do {
            timeZoneID = TimeZone.current.identifier
            let components = civilComponents(from: selectedStart)
            let date = try CivilTimeResolver.resolve(day: AcademicDate(components.day), time: components.time,
                                                    timeZoneID: timeZoneID)
            baseDraft = try RetrospectiveDraft(context: context, timeZoneID: timeZoneID, startedAt: date)
            draft = nil; selectedActivity = nil; minutes = ""; hasPendingCard = true
            error = nil; isBuilding = true
        } catch { handle(error) }
    }

    func selectActivity() {
        guard enabled, !busy, let contextID else { return }
        picker = factory(contextID)
    }
    func select(_ activity: ActivityDefinition) async -> String? {
        guard enabled, !busy, activity.teachingContextId == contextID else { return "La actividad no pertenece al contexto seleccionado." }
        selectedActivity = .init(id: activity.id, name: activity.name); await updateCurrentIfComplete(); return error
    }
    func updateMinutes(_ value: String) {
        minutes = value
        minutesSaveTask?.cancel()
        minutesSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await self?.updateCurrentIfComplete()
        }
    }
    func addAnother() async {
        minutesSaveTask?.cancel()
        await updateCurrentIfComplete()
        guard canAddAnother else { return }
        hasPendingCard = true; selectedActivity = nil; minutes = ""; error = nil
    }
    func removeLast() async {
        minutesSaveTask?.cancel()
        guard enabled, !busy, canRemoveLast else { return }
        if hasPendingCard { hasPendingCard = false; restoreCurrentFromLastPeriod(); return }
        guard var candidate = draft else { return }
        candidate.removeLast()
        do {
            if candidate.periods.isEmpty {
                try await service.discard(candidate); draft = nil; hasPendingCard = true; selectedActivity = nil; minutes = ""
            } else {
                try await service.save(candidate); draft = candidate; restoreCurrentFromLastPeriod()
            }
            error = nil
        } catch { handle(error) }
    }
    func save() async {
        minutesSaveTask?.cancel()
        await updateCurrentIfComplete()
        guard enabled, !busy, !didSave, let draft, canSave else { return }
        busy = true; defer { busy = false }
        do { try await service.prepare(draft); if enabled { didSave = true } } catch { handle(error) }
    }
    func discard() async {
        minutesSaveTask?.cancel()
        guard enabled, !busy else { return }
        if let draft {
            busy = true; defer { busy = false }
            do { try await service.discard(draft) } catch { handle(error); return }
        }
        self.draft = nil; baseDraft = nil; selectedActivity = nil; minutes = ""
        hasPendingCard = true; isBuilding = false; timeZoneID = TimeZone.current.identifier
        selectedStart = Date().addingTimeInterval(-3600); error = nil
    }

    private var parsedDuration: TimeInterval? {
        guard let value = Double(minutes.replacingOccurrences(of: ",", with: ".")), value.isFinite, value > 0 else { return nil }
        return value * 60
    }
    private func updateCurrentIfComplete() async {
        guard enabled, let activity = selectedActivity, let duration = parsedDuration, let base = baseDraft else { return }
        do {
            var candidate = draft ?? base
            if hasPendingCard { try candidate.append(activity: activity, duration: duration) }
            else { try candidate.editLast(activity: activity, duration: duration) }
            draft = candidate; hasPendingCard = false; error = nil
            try await service.save(candidate)
        } catch { handle(error) }
    }
    private func restoreCurrentFromLastPeriod() {
        guard let draft, let period = draft.periods.last, let activity = period.activity else { return }
        selectedActivity = activity
        minutes = Self.formattedMinutes(period.endedAt.timeIntervalSince(period.startedAt))
    }
    private static func formattedMinutes(_ seconds: TimeInterval) -> String {
        (seconds / 60).formatted(.number.precision(.fractionLength(0...2)))
    }
    private func civilComponents(from date: Date) -> (day: String, time: String) {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: timeZoneID); formatter.dateFormat = "yyyy-MM-dd"
        let day = formatter.string(from: date); formatter.dateFormat = "HH:mm"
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
        case CivilTimeError.ambiguousTime: return "Esa hora es ambigua por el cambio horario. Selecciona otra hora."
        case CivilTimeError.nonexistentTime: return "Esa hora no existe por el cambio horario. Selecciona otra."
        case CivilTimeError.invalidTime: return "Revisa la fecha y la hora seleccionadas."
        case RetrospectiveError.invalidDuration: return "Introduce una duración positiva en minutos."
        case RetrospectiveError.outsideAcademicPeriod: return "El bloque debe estar dentro del periodo académico."
        default: return sessionEditMessage(value)
        }
    }
}

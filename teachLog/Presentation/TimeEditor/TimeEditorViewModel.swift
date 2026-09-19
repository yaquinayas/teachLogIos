import Foundation
import Observation

@MainActor final class PeriodDistributionPicker: Identifiable {
    let id = UUID()
    let model: ActivityPickerModel
    let draft: PeriodDistributionDraft

    init(model: ActivityPickerModel, draft: PeriodDistributionDraft) {
        self.model = model
        self.draft = draft
    }
}

@MainActor @Observable final class PeriodDistributionSelection: Identifiable {
    let id = UUID()
    var draft: PeriodDistributionDraft
    var picker: PeriodDistributionPicker?

    init(draft: PeriodDistributionDraft) {
        self.draft = draft
        picker = nil
    }

}

@MainActor @Observable final class TimeEditorViewModel: Identifiable {
    let id: UUID
    private(set) var draft: SessionEditDraft?
    private(set) var preparedState: SyncState?
    private(set) var isBusy = false
    private(set) var didSave = false
    private(set) var didDiscard = false
    private(set) var errorMessage: String?
    var distribution: PeriodDistributionSelection?
    var activityNames: [UUID: String] = [:]
    var onAuthenticationLost: (() -> Void)?
    private let service: any SessionTimeEditing
    private let pickerFactory: (UUID) -> ActivityPickerModel
    private var enabled = true

    init(sessionID: UUID, service: any SessionTimeEditing, makePicker: @escaping (UUID) -> ActivityPickerModel) {
        id = sessionID; self.service = service; pickerFactory = makePicker
    }
    var canSave: Bool { enabled && !isBusy && !didSave && !didDiscard && draft.map { (try? SessionEditPlan(draft: $0)) != nil } == true }
    func name(for period: DraftActivityPeriod) -> String {
        period.activity?.name ?? activityNames[period.id] ?? (period.activity == nil ? "Sin clasificar" : "Actividad sin nombre disponible")
    }
    func canDistribute(periodID: UUID) -> Bool {
        guard enabled, !isBusy, preparedState == nil,
              let period = draft?.periods.first(where: { $0.id == periodID }) else { return false }
        return period.endedAt.timeIntervalSince(period.startedAt) >= 120
    }
    func deactivate() { enabled = false; draft = nil; preparedState = nil; distribution = nil; activityNames = [:]; errorMessage = nil }

    func load() async {
        guard enabled, !isBusy else { return }
        isBusy = true; errorMessage = nil
        defer { isBusy = false }
        do { apply(try await service.open(sessionID: id)) } catch { handle(error) }
    }
    private func apply(_ state: SessionTimeEditorState) {
        guard enabled else { return }
        switch state {
        case .draft(let value): draft = value; preparedState = nil
        case .prepared(_, let state): draft = nil; preparedState = state
        }
    }
    func distribute(periodID: UUID) {
        guard canDistribute(periodID: periodID), let draft else { return }
        do { distribution = try .init(draft: draft.distribution(periodID: periodID)) }
        catch { handle(error) }
    }
    func makePicker() -> ActivityPickerModel? {
        guard enabled, let contextID = draft?.original.teachingContextId else { return nil }
        return pickerFactory(contextID)
    }
    func updateDistribution(_ draft: PeriodDistributionDraft) {
        distribution?.draft = draft
    }
    func confirm(_ distribution: PeriodDistributionDraft) async -> String? {
        guard enabled, !isBusy, var candidate = draft else { return "El editor no está disponible." }
        isBusy = true; defer { isBusy = false }
        do {
            try candidate.confirm(distribution)
            try await service.save(candidate)
            guard enabled else { return "El editor ya no está disponible." }
            draft = candidate; errorMessage = nil
            return nil
        } catch { handle(error); return sessionEditMessage(error) }
    }
    func changeRange(startedAt: Date, endedAt: Date) async {
        guard enabled, !isBusy, var candidate = draft else { return }
        isBusy = true; defer { isBusy = false }
        do {
            guard endedAt <= Date() else { throw TrackingError.invalidTimestamp }
            try candidate.changeRange(startedAt: startedAt, endedAt: endedAt)
            try await service.save(candidate)
            if enabled { draft = candidate; distribution = nil; errorMessage = nil }
        } catch { handle(error) }
    }

    func save() async {
        guard canSave, let draft else { return }
        isBusy = true; errorMessage = nil
        defer { isBusy = false }
        do {
            _ = try await service.prepare(draft)
            guard enabled else { return }
            didSave = true
            // Local commit succeeds independently of an opportunistic upload.
            Task { [service] in try? await service.synchronize() }
        } catch { handle(error) }
    }
    func retrySync() async {
        guard enabled, !isBusy else { return }
        isBusy = true; errorMessage = nil; defer { isBusy = false }
        do {
            try await service.synchronize()
            apply(try await service.open(sessionID: id))
        } catch { handle(error) }
    }
    func discard() async {
        guard enabled, !isBusy, preparedState == nil else { return }
        isBusy = true; defer { isBusy = false }
        do {
            try await service.discard(sessionID: id)
            if enabled { didDiscard = true }
        } catch { handle(error) }
    }
    private func handle(_ error: Error) {
        guard enabled else { return }
        if error is AuthenticationError || (error as? HTTPError) == .status(401) {
            deactivate(); onAuthenticationLost?()
        } else { errorMessage = sessionEditMessage(error) }
    }
}

func sessionEditMessage(_ error: Error) -> String {
    switch error {
    case SessionConflictError.conflictingSessions(let sessions): return sessionConflictMessage(sessions)
    case SessionConflictError.overlap: return "El horario se cruza con otra sesión. Revisa el historial y ajusta el rango."
    case SessionConflictError.verificationUnavailable: return "No fue posible comprobar el horario. El borrador se conserva."
    case TrackingError.invalidTimestamp: return "El horario no es válido o termina en el futuro."
    case DraftValidationError.periodOutsideSession, DraftValidationError.pauseOutsideSession:
        return "El rango debe contener todas las actividades y pausas."
    case SessionEditDraftError.staleDraft, SessionEditDraftError.staleDistribution:
        return "El borrador cambió. Cierra y vuelve a abrir el editor antes de guardar."
    case SessionEditDraftError.staleSession:
        return "La sesión cambió después de crear el borrador. Puedes descartarlo y volver a editar la sesión actual."
    case SessionEditActivityError.unavailableActivity:
        return "Una actividad no está disponible en el catálogo de este contexto. Actualiza su selección antes de guardar."
    case SessionEditActivityError.missingTeachingContext:
        return "No está disponible el contexto docente de esta sesión."
    case DraftValidationError.unclassifiedPeriod, DraftValidationError.unclassifiedTime:
        return "Asigna una actividad a todo el periodo antes de confirmar."
    case TrackingError.batchTooLarge: return "La edición supera el límite de 50 cambios. Reduce los ajustes antes de guardar."
    case SessionEditPlanError.noChanges: return "No hay cambios para guardar."
    case SessionEditPlanError.unsafeEventOrder: return "Esta distribución requiere revisión. No se guardaron cambios."
    case SessionEditDraftError.draftAlreadyPrepared, SessionEditDraftError.preparationNotConfirmed:
        return "Hay cambios guardados pendientes de sincronización."
    default: return "No fue posible completar la operación. El registro guardado se conserva."
    }
}

func sessionConflictMessage(_ sessions: [ActivitySession], timeZoneID: String = TimeZone.current.identifier) -> String {
    let formatter = DateFormatter(); formatter.timeZone = TimeZone(identifier: timeZoneID)
    formatter.dateStyle = .medium; formatter.timeStyle = .short
    let ranges = sessions.prefix(3).map { session in
        "\(formatter.string(from: session.startedAt)) — \(session.endedAt.map { formatter.string(from: $0) } ?? "en curso")"
    }.joined(separator: "\n")
    return "El horario se cruza con estas sesiones:\n" + ranges + (sessions.count > 3 ? "\nY otras sesiones." : "") + "\nRevisa el historial o ajusta el horario."
}

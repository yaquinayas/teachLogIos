import Foundation
import Observation

@MainActor @Observable final class HomeViewModel {
    enum Selection { case start, change, resume }
    private(set) var snapshot: LiveSessionSnapshot?
    private(set) var contexts: [TeachingContext] = []
    private(set) var contextsCached = false
    private(set) var isWorking = false
    private(set) var isRefreshing = false
    private(set) var isSynchronizing = false
    private(set) var errorMessage: String?
    private(set) var notice: String?
    var onAuthenticationLost: (() -> Void)?
    private let service: any LiveSessionService
    private let contextsRepository: any TeachingContextsRepository
    private let catalog: any ActivityCatalogRepository
    private let cache: any CatalogCache
    private let teacherID: UUID
    private var enabled = true
    var retrospective: RetrospectiveViewModel?
    var recoveryEditor: TimeEditorViewModel?
    var pendingEditor: TimeEditorViewModel?
    private var continuedSessionID: UUID?
    private var openRetrospectiveWhenAvailable = false
    private let recoveryService: (any SessionRecovering)?
    private let editorFactory: ((UUID) -> TimeEditorViewModel)?
    private let retrospectiveFactory: (([TeachingContext]) -> RetrospectiveViewModel)?
    private let suggestionFactory: ((UUID, [ActivityTaxonomyReference]) -> ActivitySuggestionsViewModel)?

    init(service: any LiveSessionService, contexts: any TeachingContextsRepository,
         catalog: any ActivityCatalogRepository, cache: any CatalogCache, teacherID: UUID,
         makeRetrospective: (([TeachingContext]) -> RetrospectiveViewModel)? = nil,
         recovery: (any SessionRecovering)? = nil, makeEditor: ((UUID) -> TimeEditorViewModel)? = nil,
         makeSuggestions: ((UUID, [ActivityTaxonomyReference]) -> ActivitySuggestionsViewModel)? = nil) {
        self.service = service; contextsRepository = contexts; self.catalog = catalog; self.cache = cache; self.teacherID = teacherID; retrospectiveFactory = makeRetrospective; recoveryService = recovery; editorFactory = makeEditor; suggestionFactory = makeSuggestions
    }
    func deactivate() { enabled = false; snapshot = nil; contexts = []; retrospective?.deactivate(); retrospective = nil; recoveryEditor?.deactivate(); recoveryEditor = nil; pendingEditor?.deactivate(); pendingEditor = nil; continuedSessionID = nil; openRetrospectiveWhenAvailable = false }
    var canRegisterPast: Bool { enabled && retrospectiveFactory != nil && !contexts.isEmpty }
    func registerPast() {
        guard canRegisterPast, !isWorking, let factory = retrospectiveFactory else { return }
        let model = factory(contexts)
        model.onAuthenticationLost = { [weak self] in self?.deactivate(); self?.onAuthenticationLost?() }
        retrospective = model
    }
    func registerPastFromReminder() {
        openRetrospectiveWhenAvailable = true
        openRequestedRetrospectiveIfPossible()
    }
    func needsRecovery(_ session: ActivitySession, at now: Date) -> Bool {
        enabled && recoveryService != nil && continuedSessionID != session.id && SessionRecoveryPolicy.requiresRecovery(session, at: now)
    }
    func continueRecovered() { continuedSessionID = snapshot?.active?.id }
    func completeRecovered(at date: Date) async {
        guard enabled, !isWorking, let recoveryService, let editorFactory else { return }
        isWorking = true; errorMessage = nil; defer { isWorking = false }
        do {
            let id = try await recoveryService.completeRecovered(at: date)
            try await reload()
            guard enabled else { return }
            let editor = editorFactory(id)
            editor.onAuthenticationLost = { [weak self] in self?.deactivate(); self?.onAuthenticationLost?() }
            recoveryEditor = editor
            Task { await synchronize() }
        } catch { handle(error) }
    }
    func discardRecovered() async {
        guard let recoveryService else { return }
        _ = await perform { try await recoveryService.discardRecovered() }
    }
    func completePending(sessionID: UUID) {
        guard enabled, !isWorking, let editorFactory,
              let session = snapshot?.recent.first(where: { $0.id == sessionID }),
              session.state == .completed, session.unclassifiedDuration(at: Date()) > 0.001 else { return }
        pendingEditor?.deactivate()
        let editor = editorFactory(sessionID)
        editor.onAuthenticationLost = { [weak self] in self?.deactivate(); self?.onAuthenticationLost?() }
        pendingEditor = editor
    }

    func refresh() async {
        guard enabled, !isRefreshing, !isWorking else { return }
        isRefreshing = true; errorMessage = nil
        defer { isRefreshing = false }
        do { try await reload() } catch { handle(error); return }
        do {
            let result = try await contextsRepository.contexts()
            guard enabled else { return }
            contexts = result.items; contextsCached = result.isCached
        } catch { handle(error) }
        guard enabled else { return }
        do { try await service.refreshRemote() } catch { handle(error) }
        guard enabled else { return }
        do { try await reload() } catch { handle(error) }
        openRequestedRetrospectiveIfPossible()
        await synchronize()
    }
    func picker(for selection: Selection) -> ActivityPickerModel {
        ActivityPickerModel(contextID: selection == .start ? nil : snapshot?.active?.teachingContextId,
            contexts: contexts, canChangeContext: selection == .start, repository: catalog, cache: cache, teacherID: teacherID,
            makeSuggestions: suggestionFactory)
    }
    func select(_ activity: ActivityDefinition, for selection: Selection) async -> String? {
        let success = await perform {
            switch selection {
            case .start:
                guard let context = activity.teachingContextId else { throw LiveSessionError.invalidSelection }
                try await self.service.start(contextID: context, activity: activity)
            case .change: try await self.service.changeActivity(activity)
            case .resume: try await self.service.resume(activity: activity)
            }
        }
        return success ? nil : errorMessage ?? "No fue posible guardar el cambio."
    }
    func pause() async { _ = await perform { try await self.service.pause() } }
    func resume() async { _ = await perform { try await self.service.resume(activity: nil) } }
    func complete() async {
        if await perform({ try await self.service.complete() }) { notice = "Sesión finalizada" }
    }
    func retrospectiveDidSave() { notice = "Actividad pasada guardada" }
    private func perform(_ action: () async throws -> Void) async -> Bool {
        guard enabled, !isWorking else { return false }
        isWorking = true; errorMessage = nil; notice = nil
        defer { isWorking = false }
        do { try await action() }
        catch { handle(error); try? await reload(); return false }
        guard enabled else { return false }
        do { try await reload() }
        catch { errorMessage = "El cambio se guardó, pero no fue posible actualizar la vista." }
        Task { await synchronize() }
        return true
    }
    func synchronize() async {
        guard enabled, !isSynchronizing else { return }
        isSynchronizing = true
        defer { isSynchronizing = false }
        do { try await service.synchronize() }
        catch {
            if !permitsOfflinePresentation(error) { handle(error) }
        }
        do { try await reload() } catch { handle(error) }
    }
    private func reload() async throws {
        let value = try await service.snapshot()
        if enabled { snapshot = value }
    }
    private func openRequestedRetrospectiveIfPossible() {
        guard openRetrospectiveWhenAvailable, canRegisterPast else { return }
        openRetrospectiveWhenAvailable = false
        registerPast()
    }
    private func handle(_ error: Error) {
        guard enabled else { return }
        if error is AuthenticationError || (error as? HTTPError) == .status(401) {
            deactivate(); onAuthenticationLost?(); return
        }
        if case LiveSessionError.remoteConflict = error {
            errorMessage = "Existe otra sesión activa en el servidor. Tu registro local se conserva y requiere revisión."
        } else if case LiveSessionError.invalidSelection = error {
            errorMessage = "Selecciona un contexto y una actividad disponibles."
        } else {
            errorMessage = "No fue posible actualizar toda la información. Los cambios guardados en este dispositivo se conservan."
        }
    }
    private func permitsOfflinePresentation(_ error: Error) -> Bool {
        error is URLError // Status remains visible through the persisted pending indicator.
    }
}

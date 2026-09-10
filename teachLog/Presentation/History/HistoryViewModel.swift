import Foundation
import Observation

@MainActor @Observable final class HistoryViewModel {
    private(set) var sessions: [ActivitySession] = []
    private(set) var syncStates: [UUID: SyncState] = [:]
    private(set) var activityNames: [UUID: String] = [:]
    private(set) var isLoading = false
    var hasMore: Bool { localHasMore || remoteHasMore }
    private(set) var errorMessage: String?
    var onAuthenticationLost: (() -> Void)?
    var editor: TimeEditorViewModel?
    private let makeEditor: ((UUID) -> TimeEditorViewModel)?
    var canEdit: Bool { enabled && makeEditor != nil }
    private let repository: any TrackingRepository
    private let teacherID: UUID
    private let cache: (any CatalogCache)?
    private let pageLoader: (any HistoryPageLoader)?
    private var remoteOffset = 0
    private var remoteHasMore: Bool
    private var localHasMore = false
    private var limit = 20
    private var enabled = true

    init(repository: any TrackingRepository, teacherID: UUID, cache: (any CatalogCache)? = nil,
         pageLoader: (any HistoryPageLoader)? = nil, makeEditor: ((UUID) -> TimeEditorViewModel)? = nil) {
        self.repository = repository; self.teacherID = teacherID; self.cache = cache
        self.pageLoader = pageLoader; remoteHasMore = pageLoader != nil
        self.makeEditor = makeEditor
    }
    func deactivate() { enabled = false; editor?.deactivate(); editor = nil; sessions = []; syncStates = [:]; activityNames = [:] }
    func edit(sessionID: UUID) {
        guard enabled, sessions.contains(where: { $0.id == sessionID && $0.state == .completed }), let makeEditor else { return }
        editor?.deactivate()
        let value = makeEditor(sessionID)
        value.activityNames = activityNames
        value.onAuthenticationLost = { [weak self] in self?.deactivate(); self?.onAuthenticationLost?() }
        editor = value
    }
    func load(more: Bool = false) async {
        guard enabled, !isLoading else { return }
        isLoading = true; errorMessage = nil
        defer { isLoading = false }
        let requested = more ? limit + 20 : limit
        do {
            try await readLocal(limit: requested)
            guard enabled else { return }
            if let pageLoader, !more || remoteHasMore {
                if !more { remoteOffset = 0; remoteHasMore = true }
                let offset = more ? remoteOffset : 0
                do {
                    let count = try await pageLoader.load(limit: 20, offset: offset)
                    guard enabled else { return }
                    remoteOffset = offset + count; remoteHasMore = count == 20
                } catch {
                    guard enabled else { return }
                    if error is AuthenticationError || (error as? HTTPError) == .status(401) {
                        deactivate(); onAuthenticationLost?(); return
                    }
                    errorMessage = "No fue posible actualizar el historial del servidor. Se muestran las sesiones guardadas."
                }
                try await readLocal(limit: requested)
            }
        } catch {
            if enabled { errorMessage = "No fue posible cargar las sesiones guardadas." }
        }
    }
    private func readLocal(limit requested: Int) async throws {
            let rows = try await repository.recentSessions(teacherID: teacherID, limit: requested + 1)
            var states: [UUID: SyncState] = [:]
            var names: [UUID: String] = [:]
            for session in rows.prefix(requested) {
                states[session.id] = try await repository.syncState(sessionID: session.id, teacherID: teacherID)
                for segment in session.segments {
                    if let name = segment.activity.name { names[segment.id] = name }
                    else if let context = session.teachingContextId,
                            let activity = try? await cache?.activity(id: segment.activity.id, teacherID: teacherID, contextID: context) {
                        names[segment.id] = activity.name
                    }
                }
            }
            guard enabled else { return }
            sessions = Array(rows.prefix(requested)); syncStates = states; activityNames = names
            localHasMore = rows.count > requested; limit = requested
    }
}

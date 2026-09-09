import Foundation
import Observation

@MainActor @Observable final class HistoryViewModel {
    private(set) var sessions: [ActivitySession] = []
    private(set) var syncStates: [UUID: SyncState] = [:]
    private(set) var activityNames: [UUID: String] = [:]
    private(set) var isLoading = false
    private(set) var hasMore = false
    private(set) var errorMessage: String?
    private let repository: any TrackingRepository
    private let teacherID: UUID
    private let cache: (any CatalogCache)?
    private var limit = 20
    private var enabled = true

    init(repository: any TrackingRepository, teacherID: UUID, cache: (any CatalogCache)? = nil) {
        self.repository = repository; self.teacherID = teacherID; self.cache = cache
    }
    func deactivate() { enabled = false; sessions = []; syncStates = [:]; activityNames = [:] }
    func load(more: Bool = false) async {
        guard enabled, !isLoading else { return }
        isLoading = true; errorMessage = nil
        defer { isLoading = false }
        let requested = more ? limit + 20 : limit
        do {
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
            hasMore = rows.count > requested; limit = requested
        } catch {
            if enabled { errorMessage = "No fue posible cargar las sesiones guardadas." }
        }
    }
}

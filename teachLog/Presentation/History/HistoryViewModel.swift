import Foundation
import Observation

@MainActor @Observable final class HistoryViewModel {
    private(set) var sessions: [ActivitySession] = []
    private(set) var syncStates: [UUID: SyncState] = [:]
    private(set) var isLoading = false
    private(set) var hasMore = false
    private(set) var errorMessage: String?
    private let repository: any TrackingRepository
    private let teacherID: UUID
    private var limit = 20
    private var enabled = true

    init(repository: any TrackingRepository, teacherID: UUID) {
        self.repository = repository; self.teacherID = teacherID
    }
    func deactivate() { enabled = false; sessions = []; syncStates = [:] }
    func load(more: Bool = false) async {
        guard enabled, !isLoading else { return }
        isLoading = true; errorMessage = nil
        defer { isLoading = false }
        let requested = more ? limit + 20 : limit
        do {
            let rows = try await repository.recentSessions(teacherID: teacherID, limit: requested + 1)
            var states: [UUID: SyncState] = [:]
            for session in rows.prefix(requested) {
                states[session.id] = try await repository.syncState(sessionID: session.id, teacherID: teacherID)
            }
            guard enabled else { return }
            sessions = Array(rows.prefix(requested)); syncStates = states
            hasMore = rows.count > requested; limit = requested
        } catch {
            if enabled { errorMessage = "No fue posible cargar las sesiones guardadas." }
        }
    }
}

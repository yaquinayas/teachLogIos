import Foundation

actor DefaultHistoryPageLoader: HistoryPageLoader {
    private let remote: any SessionHistoryRemote
    private let local: any TrackingRepository
    private let teacherID: UUID
    init(remote: any SessionHistoryRemote, local: any TrackingRepository, teacherID: UUID) {
        self.remote = remote; self.local = local; self.teacherID = teacherID
    }
    func load(limit: Int, offset: Int) async throws -> Int {
        let sessions = try await remote.page(limit: limit, offset: offset)
        for session in sessions {
            try Task.checkCancellation()
            try await local.importRemote(session, teacherID: teacherID)
        }
        return sessions.count
    }
}

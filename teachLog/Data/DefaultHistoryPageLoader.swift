import Foundation

actor DefaultHistoryPageLoader: HistoryPageLoader {
    private let remote: any SessionHistoryRemote
    private let local: any TrackingRepository
    private let teacherID: UUID
    private let filter: SessionHistoryFilter
    init(remote: any SessionHistoryRemote, local: any TrackingRepository, teacherID: UUID,
         filter: SessionHistoryFilter = .init()) {
        self.remote = remote; self.local = local; self.teacherID = teacherID
        self.filter = filter
    }
    func load(limit: Int, offset: Int) async throws -> Int {
        let snapshots = try await remote.page(limit: limit, offset: offset, filter: filter)
        for snapshot in snapshots {
            try Task.checkCancellation()
            try await local.importRemote(snapshot, teacherID: teacherID)
        }
        return snapshots.count
    }
}

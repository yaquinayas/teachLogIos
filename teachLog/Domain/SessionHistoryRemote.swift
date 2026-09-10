import Foundation

enum SessionHistoryError: Error { case invalidPagination, invalidDateRange }

struct SessionHistoryFilter: Sendable {
    var state: SessionState?
    var academicPeriodID: UUID?
    var courseID: UUID?
    var groupID: UUID?
    var teachingContextID: UUID?
    var startedFrom: Date?
    var startedTo: Date?
}

protocol SessionHistoryRemote: Sendable {
    func page(limit: Int, offset: Int, filter: SessionHistoryFilter) async throws -> [RemoteSessionSnapshot]
}

extension SessionHistoryRemote {
    func page(limit: Int, offset: Int) async throws -> [RemoteSessionSnapshot] {
        try await page(limit: limit, offset: offset, filter: .init())
    }
}

protocol HistoryPageLoader: Sendable {
    /// Returns the number of remote records imported or preserved locally.
    func load(limit: Int, offset: Int) async throws -> Int
}

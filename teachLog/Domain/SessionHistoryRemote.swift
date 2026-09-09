import Foundation

enum SessionHistoryError: Error { case invalidPagination }

protocol SessionHistoryRemote: Sendable {
    func page(limit: Int, offset: Int) async throws -> [ActivitySession]
}

protocol HistoryPageLoader: Sendable {
    /// Returns the number of remote records imported or preserved locally.
    func load(limit: Int, offset: Int) async throws -> Int
}

import Foundation

public struct TeachingContextsResult: Sendable {
    public let items: [TeachingContext]
    public let cachedAt: Date
    public let isCached: Bool
}

public protocol TeachingContextsRepository: Sendable {
    func contexts() async throws -> TeachingContextsResult
}

public enum TeachingContextsError: Error { case invalidResponse, noCachedData }

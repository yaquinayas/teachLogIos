import Foundation

public struct ActivityCatalogPage: Codable, Sendable {
    public let items: [ActivityDefinition]
    public let limit: Int
    public let offset: Int
    public let isCached: Bool
    public let cachedAt: Date?
    public init(items: [ActivityDefinition], limit: Int, offset: Int, isCached: Bool = false, cachedAt: Date? = nil) {
        self.items = items
        self.limit = limit
        self.offset = offset
        self.isCached = isCached
        self.cachedAt = cachedAt
    }
}

public protocol ActivityCatalogRepository: Sendable {
    func activities(contextID: UUID, search: String, limit: Int, offset: Int) async throws -> ActivityCatalogPage
}

public enum ActivityCatalogError: Error, Equatable {
    case invalidPagination
    case invalidResponse
}

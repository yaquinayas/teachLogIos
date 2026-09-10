import Foundation

public enum ActivitySuggestionStatus: String, Codable, Sendable {
    case pending = "Pending"
    case approved = "Approved"
    case rejected = "Rejected"
    case cancelled = "Cancelled"
}

public struct ActivitySuggestion: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let teacherID: UUID
    public let teachingContextID: UUID
    public let category: ActivityTaxonomyReference
    public let model: ActivityTaxonomyReference
    public let proposedName: String
    public let proposedDescription: String?
    public let status: ActivitySuggestionStatus
    public let reviewComment: String?
    public let createdActivityDefinitionID: UUID?
    public let createdAt: Date
    public let updatedAt: Date
}

public struct NewActivitySuggestion: Sendable {
    public let teachingContextID: UUID
    public let categoryID: UUID
    public let proposedName: String
    public let proposedDescription: String?
}

public protocol ActivitySuggestionRepository: Sendable {
    func suggestions() async throws -> [ActivitySuggestion]
    func suggestion(id: UUID) async throws -> ActivitySuggestion
    func create(_ suggestion: NewActivitySuggestion) async throws -> ActivitySuggestion
    func update(id: UUID, name: String, description: String?) async throws -> ActivitySuggestion
    func delete(id: UUID) async throws
}

public enum ActivitySuggestionError: Error, Equatable {
    case invalidResponse
    case invalidName
    case notPending
}

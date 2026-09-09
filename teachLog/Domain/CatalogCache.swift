import Foundation

public protocol CatalogCache: Sendable {
    func saveContexts(_ contexts: [TeachingContext], teacherID: UUID, at: Date) async throws
    func contexts(teacherID: UUID) async throws -> TeachingContextsResult?
    func savePage(_ page: ActivityCatalogPage, teacherID: UUID, contextID: UUID, search: String, requestedLimit: Int, at: Date) async throws
    func page(teacherID: UUID, contextID: UUID, search: String, limit: Int, offset: Int) async throws -> ActivityCatalogPage?
    func recent(teacherID: UUID, contextID: UUID) async throws -> [ActivityDefinition]
    func markUsed(_ activity: ActivityDefinition, teacherID: UUID, at: Date) async throws
    func activity(id: UUID, teacherID: UUID, contextID: UUID) async throws -> ActivityDefinition?
}

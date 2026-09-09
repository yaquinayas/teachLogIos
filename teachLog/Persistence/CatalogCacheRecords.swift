import Foundation
import SwiftData

@Model final class TeachingContextRecord {
    @Attribute(.unique) var key: String
    var teacherID: UUID
    var id: UUID
    var payloadData: Data
    var cachedAt: Date
    init(_ item: TeachingContext, teacherID: UUID, at: Date) throws {
        key = "\(teacherID):\(item.id)"; self.teacherID = teacherID; id = item.id
        payloadData = try JSONEncoder().encode(item); cachedAt = at
    }
}

@Model final class ActivityDefinitionRecord {
    @Attribute(.unique) var key: String
    var teacherID: UUID
    var contextID: UUID
    var id: UUID
    var payloadData: Data
    var cachedAt: Date
    var lastUsedAt: Date?
    init(_ item: ActivityDefinition, teacherID: UUID, contextID: UUID, at: Date) throws {
        key = "\(teacherID):\(contextID):\(item.id)"; self.teacherID = teacherID
        self.contextID = contextID; id = item.id
        payloadData = try JSONEncoder().encode(item); cachedAt = at
    }
}

/// Exact query pages distinguish a cached subset from a complete catalog.
@Model final class ActivityCatalogPageRecord {
    @Attribute(.unique) var key: String
    var queryKey: String
    var offset: Int
    var payloadData: Data
    var cachedAt: Date
    init(key: String, queryKey: String, page: ActivityCatalogPage, at: Date) throws {
        self.key = key; self.queryKey = queryKey; offset = page.offset
        payloadData = try JSONEncoder().encode(page); cachedAt = at
    }
}

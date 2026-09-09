import Foundation
import SwiftData

@ModelActor actor SwiftDataCatalogCache: CatalogCache {
    func saveContexts(_ contexts: [TeachingContext], teacherID: UUID, at: Date) throws {
        try transaction {
            let existing = try modelContext.fetch(FetchDescriptor<TeachingContextRecord>(predicate: #Predicate { $0.teacherID == teacherID }))
            for record in existing where !contexts.contains(where: { $0.id == record.id }) { modelContext.delete(record) }
            for item in contexts {
                if let record = existing.first(where: { $0.id == item.id }) {
                    record.payloadData = try JSONEncoder().encode(item); record.cachedAt = at
                } else { modelContext.insert(try TeachingContextRecord(item, teacherID: teacherID, at: at)) }
            }
        }
    }
    func contexts(teacherID: UUID) throws -> TeachingContextsResult? {
        let records = try modelContext.fetch(FetchDescriptor<TeachingContextRecord>(predicate: #Predicate { $0.teacherID == teacherID }, sortBy: [SortDescriptor(\.cachedAt)]))
        guard let first = records.first else { return nil }
        return TeachingContextsResult(items: try records.map { try JSONDecoder().decode(TeachingContext.self, from: $0.payloadData) }, cachedAt: first.cachedAt, isCached: true)
    }
    func savePage(_ page: ActivityCatalogPage, teacherID: UUID, contextID: UUID, search: String, requestedLimit: Int, at: Date) throws {
        let query = try queryKey(teacherID, contextID, search, requestedLimit)
        let key = query + ":\(page.offset)"
        try transaction {
            let pages = try modelContext.fetch(FetchDescriptor<ActivityCatalogPageRecord>(predicate: #Predicate { $0.queryKey == query }))
            if page.offset == 0 {
                for old in pages where old.offset != 0 { modelContext.delete(old) }
            }
            if let record = pages.first(where: { $0.key == key }) {
                record.payloadData = try JSONEncoder().encode(page); record.cachedAt = at
            } else { modelContext.insert(try ActivityCatalogPageRecord(key: key, queryKey: query, page: page, at: at)) }
            for item in page.items {
                guard item.teachingContextId == contextID else { throw ActivityCatalogError.invalidResponse }
                if let existing = try record(item.id, teacherID, contextID) {
                    existing.payloadData = try JSONEncoder().encode(item); existing.cachedAt = at
                } else { modelContext.insert(try ActivityDefinitionRecord(item, teacherID: teacherID, contextID: contextID, at: at)) }
            }
        }
    }
    func page(teacherID: UUID, contextID: UUID, search: String, limit: Int, offset: Int) throws -> ActivityCatalogPage? {
        let key = try queryKey(teacherID, contextID, search, limit) + ":\(offset)"
        let records = try modelContext.fetch(FetchDescriptor<ActivityCatalogPageRecord>(predicate: #Predicate { $0.key == key }))
        guard let record = records.first else { return nil }
        let page = try JSONDecoder().decode(ActivityCatalogPage.self, from: record.payloadData)
        return ActivityCatalogPage(items: page.items, limit: page.limit, offset: page.offset, isCached: true, cachedAt: record.cachedAt)
    }
    func recent(teacherID: UUID, contextID: UUID) throws -> [ActivityDefinition] {
        var descriptor = FetchDescriptor<ActivityDefinitionRecord>(predicate: #Predicate {
            $0.teacherID == teacherID && $0.contextID == contextID && $0.lastUsedAt != nil
        }, sortBy: [SortDescriptor(\.lastUsedAt, order: .reverse)])
        descriptor.fetchLimit = 10
        return try modelContext.fetch(descriptor).map { try JSONDecoder().decode(ActivityDefinition.self, from: $0.payloadData) }.filter(\.isActive)
    }
    func markUsed(_ activity: ActivityDefinition, teacherID: UUID, at: Date) throws {
        guard let contextID = activity.teachingContextId else { throw ActivityCatalogError.invalidResponse }
        try transaction {
            if let existing = try record(activity.id, teacherID, contextID) { existing.lastUsedAt = at }
            else {
                let item = try ActivityDefinitionRecord(activity, teacherID: teacherID, contextID: contextID, at: at)
                item.lastUsedAt = at; modelContext.insert(item)
            }
        }
    }
    func activity(id: UUID, teacherID: UUID, contextID: UUID) throws -> ActivityDefinition? {
        try record(id, teacherID, contextID).map { try JSONDecoder().decode(ActivityDefinition.self, from: $0.payloadData) }
    }
    private func record(_ id: UUID, _ teacherID: UUID, _ contextID: UUID) throws -> ActivityDefinitionRecord? {
        let key = "\(teacherID):\(contextID):\(id)"
        return try modelContext.fetch(FetchDescriptor<ActivityDefinitionRecord>(predicate: #Predicate { $0.key == key })).first
    }
    private func queryKey(_ teacher: UUID, _ context: UUID, _ search: String, _ limit: Int) throws -> String {
        String(decoding: try JSONEncoder().encode([teacher.uuidString, context.uuidString, search, String(limit)]), as: UTF8.self)
    }
    private func transaction<T>(_ work: () throws -> T) throws -> T {
        modelContext.autosaveEnabled = false
        do { let result = try work(); try modelContext.save(); return result }
        catch { modelContext.rollback(); throw error }
    }
}

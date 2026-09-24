import Foundation
import Observation

struct ActivityPickerGroup: Identifiable, Equatable {
    let id: String
    let title: String
    let activities: [ActivityDefinition]

    static func grouped(_ activities: [ActivityDefinition]) -> [ActivityPickerGroup] {
        let values = Dictionary(grouping: activities) { activity in
            activity.category?.id.uuidString.lowercased() ?? "uncategorized"
        }
        return values.compactMap { id, items in
            guard let first = items.first else { return nil }
            return ActivityPickerGroup(
                id: id,
                title: first.category?.name ?? "Sin categoría",
                activities: items.sorted { lhs, rhs in
                    lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
                }
            )
        }
        .sorted { lhs, rhs in
            if lhs.id == "uncategorized" { return false }
            if rhs.id == "uncategorized" { return true }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }
}

@MainActor @Observable final class ActivityPickerModel: Identifiable {
    let id = UUID()
    var contextID: UUID?
    var search = ""
    private(set) var items: [ActivityDefinition] = []
    private(set) var recent: [ActivityDefinition] = []
    private(set) var isLoading = false
    private(set) var hasMore = false
    private(set) var isCached = false
    private(set) var errorMessage: String?
    let contexts: [TeachingContext]
    let canChangeContext: Bool
    private let repository: any ActivityCatalogRepository
    private let cache: any CatalogCache
    private let teacherID: UUID
    private var nextOffset = 0
    private var generation = UUID()
    var suggestions: ActivitySuggestionsViewModel?
    private let suggestionFactory: ((UUID, [ActivityTaxonomyReference]) -> ActivitySuggestionsViewModel)?

    var groupedItems: [ActivityPickerGroup] { ActivityPickerGroup.grouped(items) }

    init(contextID: UUID?, contexts: [TeachingContext], canChangeContext: Bool,
         repository: any ActivityCatalogRepository, cache: any CatalogCache, teacherID: UUID,
         makeSuggestions: ((UUID, [ActivityTaxonomyReference]) -> ActivitySuggestionsViewModel)? = nil) {
        self.contextID = contextID ?? (contexts.count == 1 ? contexts[0].id : nil)
        self.contexts = contexts; self.canChangeContext = canChangeContext
        self.repository = repository; self.cache = cache; self.teacherID = teacherID
        suggestionFactory = makeSuggestions
    }
    var canSuggest: Bool { contextID != nil && suggestionFactory != nil && !categories.isEmpty }
    private var categories: [ActivityTaxonomyReference] {
        var seen = Set<UUID>()
        return items.compactMap(\.category).filter { seen.insert($0.id).inserted }
    }
    func suggest() {
        guard let contextID, let suggestionFactory, !categories.isEmpty else { return }
        suggestions = suggestionFactory(contextID, categories)
    }
    func load(reset: Bool = true) async {
        if !reset && isLoading { return }
        if reset { generation = UUID(); items = []; recent = []; nextOffset = 0; hasMore = false; isCached = false }
        let current = generation
        guard let contextID else { isLoading = false; return }
        let query = search
        isLoading = true; errorMessage = nil
        defer { if generation == current { isLoading = false } }
        do {
            let page = try await repository.activities(contextID: contextID, search: query, limit: 20, offset: nextOffset)
            guard !Task.isCancelled, current == generation, query == search, contextID == self.contextID else { return }
            let known = Set(items.map(\.id))
            items += page.items.filter { !known.contains($0.id) }
            nextOffset = page.offset + page.limit; hasMore = page.items.count == page.limit
            isCached = isCached || page.isCached
            let choices = try await cache.recent(teacherID: teacherID, contextID: contextID)
            guard current == generation else { return }
            // Recent choices must also belong to the currently loaded query results.
            recent = query.isEmpty ? choices.filter { choice in items.contains(where: { $0.id == choice.id }) } : []
        } catch {
            guard current == generation, !Task.isCancelled else { return }
            errorMessage = "No fue posible cargar las actividades. Verifica la conexión o reintenta."
        }
    }
}

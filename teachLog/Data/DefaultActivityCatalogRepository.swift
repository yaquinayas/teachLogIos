import Foundation

public actor DefaultActivityCatalogRepository: ActivityCatalogRepository {
    private let authentication: DefaultAuthenticationRepository
    private let baseURL: URL
    private let cache: (any CatalogCache)?

    public init(authentication: DefaultAuthenticationRepository, baseURL: URL, cache: (any CatalogCache)? = nil) {
        self.authentication = authentication
        self.baseURL = baseURL
        self.cache = cache
    }

    public func activities(contextID: UUID, search: String, limit: Int = 20, offset: Int = 0) async throws -> ActivityCatalogPage {
        guard limit > 0, offset >= 0 else { throw ActivityCatalogError.invalidPagination }
        let teacherID = try await authentication.teacherID()
        guard var components = URLComponents(url: baseURL.appendingPathComponent("activity-definitions"), resolvingAgainstBaseURL: false) else {
            throw ActivityCatalogError.invalidResponse
        }
        components.queryItems = [
            .init(name: "teaching_context_id", value: contextID.uuidString.lowercased()),
            .init(name: "search", value: search),
            .init(name: "limit", value: String(limit)),
            .init(name: "offset", value: String(offset))
        ]
        // Query decoders commonly interpret a literal + as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url else { throw ActivityCatalogError.invalidResponse }
        let response: HTTPResponse
        do { response = try await authentication.sendAuthorized(URLRequest(url: url), teacherID: teacherID) }
        catch {
            if permitsCachedData(error), let page = try await cache?.page(teacherID: teacherID, contextID: contextID, search: search, limit: limit, offset: offset) { return page }
            throw error
        }
        let page = try BackendJSON.decoder().decode(ContextualDefinitionsPageDTO.self, from: response.data)
        guard page.limit > 0, page.offset == offset, page.items.count <= page.limit else {
            throw ActivityCatalogError.invalidResponse
        }
        func uuid(_ raw: String) throws -> UUID {
            guard let id = UUID(uuidString: raw) else { throw ActivityCatalogError.invalidResponse }
            return id
        }
        func taxonomy(_ dto: TaxonomyDTO?) throws -> ActivityTaxonomyReference? {
            try dto.map { .init(id: try uuid($0.id), code: $0.code, name: $0.name) }
        }
        let items = try page.items.map { dto in
            guard dto.active else { throw ActivityCatalogError.invalidResponse }
            return ActivityDefinition(id: try uuid(dto.id), code: dto.code, name: dto.name,
                description: dto.description, isActive: dto.active, teachingContextId: contextID,
                model: try taxonomy(dto.model), category: try taxonomy(dto.category))
        }
        guard Set(items.map(\.id)).count == items.count else { throw ActivityCatalogError.invalidResponse }
        let at = Date()
        let result = ActivityCatalogPage(items: items, limit: page.limit, offset: page.offset, cachedAt: at)
        try await cache?.savePage(result, teacherID: teacherID, contextID: contextID, search: search, requestedLimit: limit, at: at)
        return result
    }
}

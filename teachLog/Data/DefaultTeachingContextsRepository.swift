import Foundation

public actor DefaultTeachingContextsRepository: TeachingContextsRepository {
    private let authentication: DefaultAuthenticationRepository
    private let baseURL: URL
    private let cache: any CatalogCache
    public init(authentication: DefaultAuthenticationRepository, baseURL: URL, cache: any CatalogCache) {
        self.authentication = authentication; self.baseURL = baseURL; self.cache = cache
    }
    public func contexts() async throws -> TeachingContextsResult {
        let teacherID = try await authentication.teacherID()
        let response: HTTPResponse
        do {
            response = try await authentication.sendAuthorized(URLRequest(url: baseURL.appendingPathComponent("users/me/teaching-contexts")), teacherID: teacherID)
        } catch {
            if permitsCachedData(error), let cached = try await cache.contexts(teacherID: teacherID) { return cached }
            throw error
        }
        let dto = try BackendJSON.decoder().decode(TeachingContextsResponseDTO.self, from: response.data)
        let items = try dto.contexts.map(Self.map)
        guard Set(items.map(\.id)).count == items.count else { throw TeachingContextsError.invalidResponse }
        let date = Date()
        try await cache.saveContexts(items, teacherID: teacherID, at: date)
        return TeachingContextsResult(items: items, cachedAt: date, isCached: false)
    }
    static func map(_ dto: TeachingContextDTO) throws -> TeachingContext {
        func uuid(_ raw: String) throws -> UUID {
            guard let id = UUID(uuidString: raw) else { throw TeachingContextsError.invalidResponse }; return id
        }
        let start = try AcademicDate(dto.period.startDate), end = try AcademicDate(dto.period.endDate)
        guard start <= end else { throw TeachingContextsError.invalidResponse }
        return TeachingContext(id: try uuid(dto.id), period: .init(id: try uuid(dto.period.id), code: dto.period.code,
            label: dto.period.label, startDate: start, endDate: end),
            course: .init(id: try uuid(dto.course.id), code: dto.course.code, name: dto.course.name),
            group: .init(id: try uuid(dto.group.id), code: dto.group.code, name: dto.group.name))
    }
}

func permitsCachedData(_ error: Error) -> Bool {
    if let error = error as? URLError {
        return [.notConnectedToInternet, .timedOut, .networkConnectionLost, .cannotConnectToHost,
                .cannotFindHost, .dnsLookupFailed, .dataNotAllowed].contains(error.code)
    }
    if case HTTPError.status(let status) = error { return (500..<600).contains(status) }
    return false
}

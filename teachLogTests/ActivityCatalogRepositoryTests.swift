import Foundation
import Testing
@testable import teachLog

private actor CatalogCredentials: CredentialStore {
    func read() -> Credentials? {
        .init(accessToken: OnboardingTestFixtures.token, refreshToken: "test", tokenType: "Bearer", expiresIn: 3600, issuedAt: Date())
    }
    func save(_ credentials: Credentials) {}
    func clear() {}
}

private actor CatalogTransport: HTTPTransport {
    private(set) var requests: [URLRequest] = []
    let id: String
    let active: Bool
    init(id: String = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa", active: Bool = true) {
        self.id = id
        self.active = active
    }
    func send(_ request: URLRequest) throws -> HTTPResponse {
        requests.append(request)
        let item = ActivityDefinitionDTO(id: id, code: "PREPARATION", name: "Preparación", description: nil,
            active: active, updatedAt: "2026-09-09T12:00:00Z",
            model: TaxonomyDTO(id: OnboardingTestFixtures.versionID.uuidString, code: "ADDIE", name: "ADDIE"), category: nil)
        return HTTPResponse(data: try JSONEncoder().encode(ContextualDefinitionsPageDTO(items: [item], limit: 20, offset: 0)), statusCode: 200)
    }
}

struct ActivityCatalogRepositoryTests {
    private func repository(_ transport: CatalogTransport) -> DefaultActivityCatalogRepository {
        let base = URL(string: "https://example.com/")!
        let auth = DefaultAuthenticationRepository(store: CatalogCredentials(), transport: transport, authBaseURL: base)
        return DefaultActivityCatalogRepository(authentication: auth, baseURL: base)
    }

    @Test func contextualRequestPreservesSearchAndMapsDomain() async throws {
        let transport = CatalogTransport()
        let contextID = UUID()
        let search = "Planeación & evaluación + clase"
        let page = try await repository(transport).activities(contextID: contextID, search: search)
        let request = try #require(await transport.requests.first)
        let url = try #require(request.url)
        let query = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(url.path == "/activity-definitions")
        #expect(url.absoluteString.contains("%2B"))
        #expect(query.first { $0.name == "teaching_context_id" }?.value == contextID.uuidString.lowercased())
        #expect(query.first { $0.name == "search" }?.value == search)
        #expect(query.first { $0.name == "limit" }?.value == "20")
        #expect(page.items.first?.teachingContextId == contextID)
        #expect(page.items.first?.model?.code == "ADDIE")
        #expect(page.items.first?.name == "Preparación")
    }

    @Test func invalidPaginationDoesNotRequestNetwork() async {
        let transport = CatalogTransport()
        await #expect(throws: ActivityCatalogError.invalidPagination) {
            try await repository(transport).activities(contextID: UUID(), search: "", limit: 0)
        }
        #expect(await transport.requests.isEmpty)
    }

    @Test func invalidUUIDIsNotSilentlyReplaced() async {
        await #expect(throws: ActivityCatalogError.invalidResponse) {
            try await repository(CatalogTransport(id: "invalid")).activities(contextID: UUID(), search: "")
        }
    }

    @Test func inactiveActivityIsNotOfferedAsSelectable() async {
        await #expect(throws: ActivityCatalogError.invalidResponse) {
            try await repository(CatalogTransport(active: false)).activities(contextID: UUID(), search: "")
        }
    }
}

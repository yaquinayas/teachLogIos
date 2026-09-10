import Foundation
import Testing
@testable import teachLog

private actor SuggestionCredentials: CredentialStore {
    func read() -> Credentials? { .init(accessToken: OnboardingTestFixtures.token, refreshToken: "r", tokenType: "Bearer", expiresIn: 3600, issuedAt: Date()) }
    func save(_ credentials: Credentials) {}
    func clear() {}
}

private actor SuggestionTransport: HTTPTransport {
    var requests: [URLRequest] = []
    var status = 200
    func send(_ request: URLRequest) throws -> HTTPResponse {
        requests.append(request)
        if status != 200 { return .init(data: Data(), statusCode: status) }
        if request.httpMethod == "DELETE" { return .init(data: Data(), statusCode: 204) }
        let teacher = OnboardingTestFixtures.teacherID.uuidString.lowercased()
        let context = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
        let dto = ActivitySuggestionDTO(id: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb", teacherId: teacher,
            teachingContextId: context, category: .init(id: "cccccccc-cccc-4ccc-8ccc-cccccccccccc", code: "C", name: "Categoría"),
            model: .init(id: "dddddddd-dddd-4ddd-8ddd-dddddddddddd", code: "M", name: "Modelo"),
            proposedName: "Actividad", proposedDescription: nil, status: "Pending", reviewComment: nil,
            reviewedAt: nil, reviewedBy: nil, createdActivityDefinitionId: nil,
            createdAt: "2026-09-10T06:00:00Z", updatedAt: "2026-09-10T06:00:00.123Z")
        let data = request.url?.path == "/activity-suggestions" && request.httpMethod == "GET"
            ? try JSONEncoder().encode([dto]) : try JSONEncoder().encode(dto)
        return .init(data: data, statusCode: 200)
    }
}

struct ActivitySuggestionRepositoryTests {
    private func repository(_ transport: SuggestionTransport) -> DefaultActivitySuggestionRepository {
        .init(authentication: .init(store: SuggestionCredentials(), transport: transport,
            authBaseURL: URL(string: "https://example.com")!), baseURL: URL(string: "https://example.com")!,
            teacherID: OnboardingTestFixtures.teacherID)
    }

    @Test func listsCreatesUpdatesAndDeletesUsingDocumentedRoutes() async throws {
        let transport = SuggestionTransport(), repository = repository(transport)
        #expect(try await repository.suggestions().first?.status == .pending)
        let context = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
        let category = UUID(uuidString: "cccccccc-cccc-4ccc-8ccc-cccccccccccc")!
        _ = try await repository.create(.init(teachingContextID: context, categoryID: category,
            proposedName: "  Actividad  ", proposedDescription: "  "))
        _ = try await repository.update(id: UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!, name: "Editada", description: nil)
        try await repository.delete(id: UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!)
        let requests = await transport.requests
        #expect(requests.map(\.httpMethod) == ["GET", "POST", "GET", "PATCH", "DELETE"])
        let body = try #require(requests[1].httpBody)
        let dto = try JSONDecoder().decode(ActivitySuggestionRequestDTO.self, from: body)
        #expect(dto.proposedName == "Actividad" && dto.proposedDescription == nil)
    }

    @Test func propagatesConflictAndRejectsEmptyNameWithoutNetwork() async throws {
        let transport = SuggestionTransport(), repository = repository(transport)
        await #expect(throws: ActivitySuggestionError.invalidName) {
            try await repository.create(.init(teachingContextID: UUID(), categoryID: UUID(), proposedName: "  ", proposedDescription: nil))
        }
        await transport.setStatus(409)
        await #expect(throws: HTTPError.status(409)) { try await repository.delete(id: UUID()) }
    }
}

private extension SuggestionTransport { func setStatus(_ value: Int) { status = value } }

#if DEBUG
import Foundation

/// Opt-in UI fixture. Uses the real data/domain layers with a separate store;
/// no fixture request can reach a server or read the user's Keychain.
struct LiveSessionUITestEnvironment {
    let storeURL: URL
    let credentials: LiveUITestCredentials
    let transport: LiveUITestTransport

    static func seedRecoveryIfNeeded(repository: SwiftDataTrackingRepository, teacherID: UUID) async throws {
        guard ProcessInfo.processInfo.arguments.contains("--ui-test-live"),
              ProcessInfo.processInfo.arguments.contains("--ui-test-recovery"),
              UUID(uuidString: ProcessInfo.processInfo.environment["TEACHLOG_UI_TEST_ID"] ?? "") != nil,
              try await repository.recentSessions(teacherID: teacherID, limit: 1).isEmpty else { return }
        _ = try await repository.start(teacherID: teacherID,
            contextID: UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!,
            activity: .init(id: UUID(uuidString: "11111111-1111-4111-8111-111111111111")!, name: "Preparar clase"),
            at: Date().addingTimeInterval(-18000))
    }
    static func current() throws -> Self? {
        guard ProcessInfo.processInfo.arguments.contains("--ui-test-live"),
              let raw = ProcessInfo.processInfo.environment["TEACHLOG_UI_TEST_ID"],
              let id = UUID(uuidString: raw) else { return nil }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("teachlog-ui-\(id.uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return Self(storeURL: directory.appendingPathComponent("test.store"),
                    credentials: try LiveUITestCredentials(),
                    transport: LiveUITestTransport(offline: ProcessInfo.processInfo.arguments.contains("--ui-test-offline")))
    }
}

actor LiveUITestCredentials: CredentialStore {
    static let teacher = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
    private var value: Credentials?
    init() throws {
        let payload = try JSONEncoder().encode(["sub": Self.teacher]).base64EncodedString()
            .replacingOccurrences(of: "=", with: "")
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        value = Credentials(accessToken: "fixture.\(payload).fixture", refreshToken: "fixture",
                            tokenType: "Bearer", expiresIn: 3600, issuedAt: Date())
    }
    func read() -> Credentials? { value }
    func save(_ credentials: Credentials) { value = credentials }
    func clear() { value = nil }
}

actor LiveUITestTransport: HTTPTransport {
    let offline: Bool
    init(offline: Bool) { self.offline = offline }
    func send(_ request: URLRequest) throws -> HTTPResponse {
        if offline { throw URLError(.notConnectedToInternet) }
        let path = request.url?.path ?? ""
        let date = "2026-09-09T12:00:00Z"
        func response<T: Encodable>(_ value: T) throws -> HTTPResponse {
            HTTPResponse(data: try JSONEncoder().encode(value), statusCode: 200)
        }
        switch path {
        case "/users/me/onboarding":
            return try response(OnboardingDTO(teacherId: LiveUITestCredentials.teacher, status: "Completed",
                completedAt: date, createdAt: date, updatedAt: date))
        case "/users/me/teaching-contexts":
            return try response(TeachingContextsResponseDTO(contexts: [.init(
                id: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
                period: .init(id: "cccccccc-cccc-4ccc-8ccc-cccccccccccc", code: "2026B", label: "2026B", startDate: "2026-07-01", endDate: "2026-12-31"),
                course: .init(id: "dddddddd-dddd-4ddd-8ddd-dddddddddddd", code: "PG", name: "Programación"),
                group: .init(id: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee", code: "A", name: "Grupo A"))]))
        case "/activity-definitions":
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let search = query.first { $0.name == "search" }?.value ?? ""
            let limit = Int(query.first { $0.name == "limit" }?.value ?? "20") ?? 20
            let offset = Int(query.first { $0.name == "offset" }?.value ?? "0") ?? 0
            let items = [
                ActivityDefinitionDTO(id: "11111111-1111-4111-8111-111111111111", code: "PREP", name: "Preparar clase", description: nil, active: true, updatedAt: date, model: nil, category: nil),
                ActivityDefinitionDTO(id: "22222222-2222-4222-8222-222222222222", code: "REVIEW", name: "Revisar evaluaciones", description: nil, active: true, updatedAt: date, model: nil, category: nil)
            ].filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
            return try response(ContextualDefinitionsPageDTO(items: Array(items.dropFirst(offset).prefix(limit)), limit: limit, offset: offset))
        case "/activity-sessions/active":
            return HTTPResponse(data: Data("null".utf8), statusCode: 200)
        case "/activity-sessions":
            return HTTPResponse(data: Data("[]".utf8), statusCode: 200)
        case "/activity-events/batch":
            let batch = try JSONDecoder().decode(EventBatchRequestDTO.self, from: request.httpBody ?? Data())
            let ids = batch.events.compactMap { event -> String? in
                if case .string(let id) = event["event_id"] { return id }; return nil
            }
            return try response(EventBatchResponseDTO(accepted: ids, ignored: [], rejected: []))
        default:
            throw URLError(.unsupportedURL)
        }
    }
}
#endif

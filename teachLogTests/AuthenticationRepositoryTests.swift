import Foundation
import Testing
@testable import teachLog

private actor MemoryCredentials: CredentialStore {
    var value: Credentials?
    init(_ value: Credentials?) { self.value = value }
    func read() -> Credentials? { value }
    func save(_ credentials: Credentials) { value = credentials }
    func clear() { value = nil }
}

private actor AuthTransport: HTTPTransport {
    var refreshCount = 0
    var authorizedCount = 0
    var refreshBody: Data?
    let refreshStatus: Int
    let protectedStatus: Int
    let refreshAccessToken: String

    init(refreshStatus: Int = 200, protectedStatus: Int = 200, refreshAccessToken: String = "new") {
        self.refreshStatus = refreshStatus
        self.protectedStatus = protectedStatus
        self.refreshAccessToken = refreshAccessToken
    }

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        if request.url?.path == "/auth/api/refresh" {
            refreshCount += 1
            refreshBody = request.httpBody
            try await Task.sleep(for: .milliseconds(20))
            let response = LoginResponseDTO(accessToken: refreshAccessToken, refreshToken: "rotated",
                                            tokenType: "Bearer", expiresIn: 3600)
            return HTTPResponse(data: try JSONEncoder().encode(response), statusCode: refreshStatus)
        }
        authorizedCount += 1
        let status = request.value(forHTTPHeaderField: "Authorization") == "Bearer old" ? 401 : protectedStatus
        return HTTPResponse(data: Data(), statusCode: status)
    }
}

private actor LoginTransport: HTTPTransport {
    func send(_ request: URLRequest) throws -> HTTPResponse {
        let response = LoginResponseDTO(accessToken: OnboardingTestFixtures.token, refreshToken: "refresh",
                                        tokenType: "Bearer", expiresIn: 3600)
        return HTTPResponse(data: try JSONEncoder().encode(response), statusCode: 200)
    }
}

private actor SuspendedTransport: HTTPTransport {
    private var response: CheckedContinuation<HTTPResponse, Never>?
    private var waiting: CheckedContinuation<Void, Never>?
    private var suspended = false
    let refresh: Bool
    init(refresh: Bool) { self.refresh = refresh }
    func waitUntilSuspended() async {
        if suspended { return }
        await withCheckedContinuation { waiting = $0 }
    }
    func resume() {
        let body = Data(#"{"access_token":"new","refresh_token":"rotated","token_type":"Bearer","expires_in":3600}"#.utf8)
        response?.resume(returning: HTTPResponse(data: body, statusCode: 200))
        response = nil
    }
    func send(_ request: URLRequest) async -> HTTPResponse {
        if refresh && request.url?.path != "/auth/api/refresh" {
            return HTTPResponse(data: Data(), statusCode: 401)
        }
        return await withCheckedContinuation { continuation in
            response = continuation
            suspended = true
            waiting?.resume()
            waiting = nil
        }
    }
}

private actor SuspendedCredentialSave: CredentialStore {
    private var credentials: Credentials?
    private var saved: CheckedContinuation<Void, Never>?
    private var waiting: CheckedContinuation<Void, Never>?
    private var suspended = false
    init(_ credentials: Credentials) { self.credentials = credentials }
    func read() -> Credentials? { credentials }
    func clear() { credentials = nil }
    func save(_ credentials: Credentials) async {
        await withCheckedContinuation { continuation in
            saved = continuation
            suspended = true
            waiting?.resume()
            waiting = nil
        }
        self.credentials = credentials
    }
    func waitUntilSaving() async {
        if suspended { return }
        await withCheckedContinuation { waiting = $0 }
    }
    func resumeSave() { saved?.resume(); saved = nil }
}

struct AuthenticationRepositoryTests {
    private let base = URL(string: "https://example.com/")!
    private func credentials(expiresIn: Int64 = 3600) -> Credentials {
        Credentials(accessToken: "old", refreshToken: "original", tokenType: "Bearer",
                    expiresIn: expiresIn, issuedAt: Date())
    }

    @Test func logoutRejectsLateProtectedResponse() async throws {
        let store = MemoryCredentials(credentials())
        let transport = SuspendedTransport(refresh: false)
        let repository = DefaultAuthenticationRepository(store: store, transport: transport, authBaseURL: base)
        let request = URLRequest(url: base)
        let task = Task { try await repository.sendAuthorized(request) }
        await transport.waitUntilSuspended()
        try await repository.logout()
        await transport.resume()
        await #expect(throws: AuthenticationError.sessionChanged) { try await task.value }
        #expect(await store.read() == nil)
    }

    @Test func logoutRejectsLateRefreshEvenWhenTransportIgnoresCancellation() async throws {
        let store = MemoryCredentials(credentials())
        let transport = SuspendedTransport(refresh: true)
        let repository = DefaultAuthenticationRepository(store: store, transport: transport, authBaseURL: base)
        let request = URLRequest(url: base)
        let task = Task { try await repository.sendAuthorized(request) }
        await transport.waitUntilSuspended()
        try await repository.logout()
        await transport.resume()
        await #expect(throws: (any Error).self) { try await task.value }
        #expect(await store.read() == nil)
        #expect(try await repository.hasCredentials() == false)
    }

    @Test func logoutClearRunsAfterSuspendedTokenSave() async throws {
        let store = SuspendedCredentialSave(credentials())
        let repository = DefaultAuthenticationRepository(store: store, transport: AuthTransport(), authBaseURL: base)
        let request = URLRequest(url: base)
        let requestTask = Task { try await repository.sendAuthorized(request) }
        await store.waitUntilSaving()
        let logout = Task { try await repository.logout() }
        while try await repository.hasCredentials() { await Task.yield() }
        await store.resumeSave()
        try await logout.value
        await #expect(throws: (any Error).self) { try await requestTask.value }
        #expect(await store.read() == nil)
    }

    @Test func ownershipPartitionUsesUUIDSubjectOnly() throws {
        let valid = Credentials(accessToken: OnboardingTestFixtures.token, refreshToken: "test", tokenType: "Bearer", expiresIn: 3600, issuedAt: Date())
        #expect(try valid.teacherID == OnboardingTestFixtures.teacherID)
        #expect(throws: AuthenticationError.invalidCredentialsResponse) { try credentials().teacherID }
    }

    @Test func concurrent401RotatesOnlyOnce() async throws {
        let store = MemoryCredentials(credentials())
        let transport = AuthTransport()
        let repository = DefaultAuthenticationRepository(store: store, transport: transport, authBaseURL: base)
        let request = URLRequest(url: base.appendingPathComponent("users/me/onboarding"))
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<12 {
                group.addTask { _ = try await repository.sendAuthorized(request) }
            }
            try await group.waitForAll()
        }
        #expect(await transport.refreshCount == 1)
        #expect(await store.read()?.refreshToken == "rotated")
        let body = try #require(await transport.refreshBody)
        let decoded = try JSONDecoder().decode([String: String].self, from: body)
        #expect(decoded == ["refresh_token": "original"])
    }

    @Test func preventiveRefreshPrecedesProtectedRequest() async throws {
        let store = MemoryCredentials(credentials(expiresIn: 10))
        let transport = AuthTransport()
        let repository = DefaultAuthenticationRepository(store: store, transport: transport, authBaseURL: base)
        _ = try await repository.sendAuthorized(URLRequest(url: base))
        #expect(await transport.refreshCount == 1)
        #expect(await transport.authorizedCount == 1)
    }

    @Test func refreshReadsEmailFromRotatedAccessToken() async throws {
        let refreshedToken = OnboardingTestFixtures.token(email: "nuevo@unicauca.edu.co")
        let store = MemoryCredentials(credentials(expiresIn: 10))
        let repository = DefaultAuthenticationRepository(store: store,
            transport: AuthTransport(refreshAccessToken: refreshedToken), authBaseURL: base)
        _ = try await repository.sendAuthorized(URLRequest(url: base))
        #expect(try await repository.email() == "nuevo@unicauca.edu.co")
    }

    @Test func loginReadsEmailFromAccessToken() async throws {
        let repository = DefaultAuthenticationRepository(store: MemoryCredentials(nil), transport: LoginTransport(), authBaseURL: base)
        try await repository.login(email: "otro@unicauca.edu.co", password: "password")
        #expect(try await repository.email() == "docente@unicauca.edu.co")
    }

    @Test func tokenWithoutEmailReturnsNoProfileEmail() {
        let value = Credentials(accessToken: OnboardingTestFixtures.token(email: nil), refreshToken: "refresh",
                                tokenType: "Bearer", expiresIn: 3600, issuedAt: Date())
        #expect(value.email == nil)
    }

    @Test func failedRefreshClearsCredentials() async throws {
        let store = MemoryCredentials(credentials())
        let repository = DefaultAuthenticationRepository(store: store, transport: AuthTransport(refreshStatus: 401), authBaseURL: base)
        await #expect(throws: HTTPError.status(401)) {
            try await repository.sendAuthorized(URLRequest(url: base))
        }
        #expect(await store.read() == nil)
    }

    @Test func second401DoesNotLoop() async throws {
        let transport = AuthTransport(protectedStatus: 401)
        let repository = DefaultAuthenticationRepository(store: MemoryCredentials(credentials()), transport: transport, authBaseURL: base)
        await #expect(throws: HTTPError.status(401)) {
            try await repository.sendAuthorized(URLRequest(url: base))
        }
        #expect(await transport.refreshCount == 1)
        #expect(await transport.authorizedCount == 2)
    }

    @Test func forbiddenDoesNotRetry() async throws {
        let stored = Credentials(accessToken: "new", refreshToken: "rotated", tokenType: "Bearer", expiresIn: 3600, issuedAt: Date())
        let transport = AuthTransport(protectedStatus: 403)
        let repository = DefaultAuthenticationRepository(store: MemoryCredentials(stored), transport: transport, authBaseURL: base)
        await #expect(throws: HTTPError.status(403)) {
            try await repository.sendAuthorized(URLRequest(url: base))
        }
        #expect(await transport.refreshCount == 0)
        #expect(await transport.authorizedCount == 1)
    }

    @Test func backendDatesAcceptBothPrecisions() throws {
        let decoder = BackendJSON.decoder()
        let first = try decoder.decode(Date.self, from: Data(#""2026-09-09T12:00:00Z""#.utf8))
        let second = try decoder.decode(Date.self, from: Data(#""2026-09-09T12:00:00.500Z""#.utf8))
        #expect(second.timeIntervalSince(first) == 0.5)
        #expect(try decoder.decode(Date.self, from: BackendJSON.encoder().encode(second)) == second)
    }

    @Test func keychainRotatesAllCredentialFieldsTogether() async throws {
        let store = KeychainCredentialStore(service: "teachLog.tests.\(UUID().uuidString)")
        let first = credentials()
        let second = Credentials(accessToken: "next", refreshToken: "next-refresh", tokenType: "Bearer", expiresIn: 1234, issuedAt: first.issuedAt)
        do {
            try await store.save(first)
            #expect(try await store.read() == first)
            try await store.save(second)
            #expect(try await store.read() == second)
            try await store.clear()
            #expect(try await store.read() == nil)
        } catch {
            try? await store.clear()
            throw error
        }
    }
}

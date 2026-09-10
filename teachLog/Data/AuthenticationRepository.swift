import Foundation

public actor DefaultAuthenticationRepository: AuthenticationRepository {
    private let store: any CredentialStore
    private let transport: any HTTPTransport
    private let authBaseURL: URL
    private let now: @Sendable () -> Date
    private var refreshTask: Task<Credentials, Error>?
    private var generation = UUID()
    private var credentialsInvalidated = false
    private var credentialWrite: Task<Void, Error>?

    public init(store: any CredentialStore, transport: any HTTPTransport,
                authBaseURL: URL, now: @escaping @Sendable () -> Date = { Date() }) {
        self.store = store
        self.transport = transport
        self.authBaseURL = authBaseURL
        self.now = now
    }

    public func hasCredentials() async throws -> Bool {
        guard !credentialsInvalidated else { return false }
        let expected = generation
        let present = try await store.read() != nil
        return present && expected == generation && !credentialsInvalidated
    }

    public func teacherID() async throws -> UUID {
        guard !credentialsInvalidated else { throw AuthenticationError.notAuthenticated }
        let expected = generation
        guard let credentials = try await store.read() else { throw AuthenticationError.notAuthenticated }
        guard expected == generation else { throw AuthenticationError.sessionChanged }
        return try credentials.teacherID
    }

    public func username() async throws -> String? {
        guard !credentialsInvalidated else { throw AuthenticationError.notAuthenticated }
        let expected = generation
        guard let credentials = try await store.read() else { throw AuthenticationError.notAuthenticated }
        guard expected == generation else { throw AuthenticationError.sessionChanged }
        return credentials.username
    }

    public func login(email: String, password: String) async throws {
        generation = UUID()
        credentialsInvalidated = true
        let expected = generation
        refreshTask?.cancel()
        refreshTask = nil
        try await persist(nil)
        guard generation == expected else { throw AuthenticationError.sessionChanged }
        let response = try await exchange(path: "auth/api/login", body: LoginRequestDTO(email: email, password: password))
        let credentials = Credentials(accessToken: response.accessToken, refreshToken: response.refreshToken,
            tokenType: response.tokenType, expiresIn: response.expiresIn, issuedAt: response.issuedAt,
            username: email.trimmingCharacters(in: .whitespacesAndNewlines))
        guard generation == expected else { throw AuthenticationError.sessionChanged }
        try await persist(credentials)
        guard generation == expected else { throw AuthenticationError.sessionChanged }
        credentialsInvalidated = false
    }

    public func logout() async throws {
        generation = UUID()
        credentialsInvalidated = true
        refreshTask?.cancel()
        refreshTask = nil
        try await persist(nil)
    }

    /// Only Data repositories use this API. Views never construct URLRequests.
    public func sendAuthorized(_ original: URLRequest, teacherID: UUID? = nil) async throws -> HTTPResponse {
        guard !credentialsInvalidated else { throw AuthenticationError.notAuthenticated }
        let expected = generation
        guard var credentials = try await store.read() else { throw AuthenticationError.notAuthenticated }
        guard expected == generation else { throw AuthenticationError.sessionChanged }
        if let teacherID, try credentials.teacherID != teacherID { throw AuthenticationError.sessionChanged }
        if credentials.expiresAt.timeIntervalSince(now()) <= 30 {
            credentials = try await refresh(using: credentials)
        }
        guard expected == generation else { throw AuthenticationError.sessionChanged }
        if let teacherID, try credentials.teacherID != teacherID { throw AuthenticationError.sessionChanged }
        var response = try await send(original, credentials: credentials)
        guard expected == generation else { throw AuthenticationError.sessionChanged }
        if response.statusCode == 401 {
            credentials = try await refresh(using: credentials)
            guard expected == generation else { throw AuthenticationError.sessionChanged }
            if let teacherID, try credentials.teacherID != teacherID { throw AuthenticationError.sessionChanged }
            response = try await send(original, credentials: credentials)
        }
        guard expected == generation else { throw AuthenticationError.sessionChanged }
        guard (200..<300).contains(response.statusCode) else { throw HTTPError.status(response.statusCode) }
        return response
    }

    private func send(_ original: URLRequest, credentials: Credentials) async throws -> HTTPResponse {
        var request = original
        request.setValue("\(credentials.tokenType) \(credentials.accessToken)", forHTTPHeaderField: "Authorization")
        return try await transport.send(request)
    }

    private func refresh(using stale: Credentials) async throws -> Credentials {
        if let refreshTask { return try await refreshTask.value }
        let expected = generation
        guard let current = try await store.read() else { throw AuthenticationError.notAuthenticated }
        guard expected == generation else { throw AuthenticationError.sessionChanged }
        // Another request may have rotated credentials while this request was in flight.
        if current != stale { return current }
        if let refreshTask { return try await refreshTask.value }
        let task = Task<Credentials, Error> {
            do {
                let response = try await self.exchange(path: "auth/api/refresh", body: RefreshTokenRequestDTO(refreshToken: current.refreshToken))
                let refreshed = Credentials(accessToken: response.accessToken, refreshToken: response.refreshToken,
                    tokenType: response.tokenType, expiresIn: response.expiresIn, issuedAt: response.issuedAt,
                    username: current.username)
                try Task.checkCancellation()
                guard self.generation == expected else { throw AuthenticationError.sessionChanged }
                try await self.persist(refreshed)
                guard self.generation == expected else { throw AuthenticationError.sessionChanged }
                return refreshed
            } catch {
                if self.generation == expected && !permitsCachedData(error) {
                    self.credentialsInvalidated = true
                    self.generation = UUID()
                    self.refreshTask = nil
                    try await self.persist(nil)
                }
                throw error
            }
        }
        refreshTask = task
        defer { if generation == expected { refreshTask = nil } }
        return try await task.value
    }

    /// Preserve write order even when an injected store suspends during save.
    /// Logout's clear must run after any earlier token write, never before it.
    private func persist(_ credentials: Credentials?) async throws {
        let previous = credentialWrite
        let store = store
        let task = Task {
            if let previous { _ = try? await previous.value }
            if let credentials { try await store.save(credentials) }
            else { try await store.clear() }
        }
        credentialWrite = task
        try await task.value
    }

    private func exchange<Body: Encodable & Sendable>(path: String, body: Body) async throws -> Credentials {
        var request = URLRequest(url: authBaseURL.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try BackendJSON.encoder().encode(body)
        let response = try await transport.send(request)
        guard (200..<300).contains(response.statusCode) else { throw HTTPError.status(response.statusCode) }
        let dto = try BackendJSON.decoder().decode(LoginResponseDTO.self, from: response.data)
        guard !dto.accessToken.isEmpty, !dto.refreshToken.isEmpty,
              !dto.tokenType.isEmpty, dto.expiresIn > 0,
              !dto.accessToken.contains("\n"), !dto.tokenType.contains("\n"),
              !dto.accessToken.contains("\r"), !dto.tokenType.contains("\r") else {
            throw AuthenticationError.invalidCredentialsResponse
        }
        return Credentials(accessToken: dto.accessToken, refreshToken: dto.refreshToken,
                           tokenType: dto.tokenType, expiresIn: dto.expiresIn, issuedAt: now(), username: nil)
    }
}

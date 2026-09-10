import Foundation

public struct Credentials: Codable, Sendable, Equatable {
    public let accessToken: String
    public let refreshToken: String
    public let tokenType: String
    public let expiresIn: Int64
    public let issuedAt: Date
    public let username: String?

    public init(accessToken: String, refreshToken: String, tokenType: String,
                expiresIn: Int64, issuedAt: Date, username: String? = nil) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.tokenType = tokenType
        self.expiresIn = expiresIn
        self.issuedAt = issuedAt
        self.username = username
    }

    public var expiresAt: Date { issuedAt.addingTimeInterval(TimeInterval(expiresIn)) }

    /// Used only to partition local data. The backend validates JWT authenticity.
    public var teacherID: UUID {
        get throws {
            let parts = accessToken.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 3 else { throw AuthenticationError.invalidCredentialsResponse }
            var payload = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
            struct Claims: Decodable { let sub: UUID }
            guard let data = Data(base64Encoded: payload),
                  let claims = try? JSONDecoder().decode(Claims.self, from: data) else {
                throw AuthenticationError.invalidCredentialsResponse
            }
            return claims.sub
        }
    }
}

public protocol CredentialStore: Sendable {
    func read() async throws -> Credentials?
    func save(_ credentials: Credentials) async throws
    func clear() async throws
}

public protocol AuthenticationRepository: Sendable {
    func login(email: String, password: String) async throws
    func logout() async throws
    func hasCredentials() async throws -> Bool
}

public enum AuthenticationError: Error, Equatable {
    case notAuthenticated
    case invalidCredentialsResponse
    case sessionChanged
}

import Foundation

public struct Credentials: Codable, Sendable, Equatable {
    public let accessToken: String
    public let refreshToken: String
    public let tokenType: String
    public let expiresIn: Int64
    public let issuedAt: Date

    public init(accessToken: String, refreshToken: String, tokenType: String,
                expiresIn: Int64, issuedAt: Date) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.tokenType = tokenType
        self.expiresIn = expiresIn
        self.issuedAt = issuedAt
    }

    public var expiresAt: Date { issuedAt.addingTimeInterval(TimeInterval(expiresIn)) }

    /// Used only to partition local data. The backend validates JWT authenticity.
    public var teacherID: UUID {
        get throws {
            guard let claims = tokenClaims else {
                throw AuthenticationError.invalidCredentialsResponse
            }
            return claims.sub
        }
    }

    public var email: String? {
        guard let claims = tokenClaims else { return nil }
        let value = claims.email?.trimmingCharacters(in: .whitespacesAndNewlines)
        return value?.isEmpty == false ? value : nil
    }

    private struct TokenClaims: Decodable { let sub: UUID; let email: String? }

    private var tokenClaims: TokenClaims? {
        let parts = accessToken.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var payload = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let data = Data(base64Encoded: payload) else { return nil }
        return try? JSONDecoder().decode(TokenClaims.self, from: data)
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

import Foundation

public struct APIConfiguration: Sendable {
    public let authBaseURL: URL
    public let formsBaseURL: URL
    public let trackingBaseURL: URL
    public let wearableBaseURL: URL
    public let onboardingFormID: UUID

    public init(bundle: Bundle = .main) throws {
        try self.init(values: bundle.infoDictionary ?? [:])
    }

    public init(values: [String: Any]) throws {
        guard let environment = values["TEACHLOG_ENVIRONMENT"] as? String,
              ["debug", "release"].contains(environment) else {
            throw ConfigurationError.invalidEnvironment
        }
        func url(_ key: String) throws -> URL {
            guard let raw = values[key] as? String,
                  let components = URLComponents(string: raw),
                  let scheme = components.scheme,
                  ["http", "https"].contains(scheme),
                  let host = components.host, !host.isEmpty,
                  components.user == nil, components.password == nil,
                  components.query == nil, components.fragment == nil,
                  !raw.contains("$("), !raw.contains("PENDIENTE"),
                  !raw.contains("REPLACE"),
                  let value = components.url else {
                throw ConfigurationError.missingOrInvalidURL(key)
            }
            let isDebugLocalHost = environment == "debug"
                && (host == "localhost" || host.hasSuffix(".local") || Self.isPrivateIPv4(host))
            guard scheme == "https" || isDebugLocalHost else {
                throw ConfigurationError.insecureURL(key)
            }
            return value
        }
        authBaseURL = try url("AUTH_BASE_URL")
        formsBaseURL = try url("FORMS_BASE_URL")
        trackingBaseURL = try url("TRACKING_BASE_URL")
        wearableBaseURL = try url("WEARABLE_BASE_URL")
        guard let raw = values["ONBOARDING_FORM_ID"] as? String,
              let id = UUID(uuidString: raw) else {
            throw ConfigurationError.invalidOnboardingFormID
        }
        onboardingFormID = id
    }

    private static func isPrivateIPv4(_ host: String) -> Bool {
        let components = host.split(separator: ".", omittingEmptySubsequences: false)
        guard components.count == 4 else { return false }
        let octets = components.compactMap { UInt8($0) }
        guard octets.count == components.count else { return false }
        return octets[0] == 10
            || (octets[0] == 172 && (16 ... 31).contains(octets[1]))
            || (octets[0] == 192 && octets[1] == 168)
            || (octets[0] == 169 && octets[1] == 254)
    }
}

public enum ConfigurationError: Error, Equatable {
    case missingOrInvalidURL(String)
    case insecureURL(String)
    case invalidEnvironment
    case invalidOnboardingFormID
}
public enum HTTPMethod: String, Sendable { case get = "GET", post = "POST", patch = "PATCH", delete = "DELETE" }

public enum TeachLogEndpoint: Sendable {
    case login, refresh, onboarding, updateOnboarding, teachingContexts
    case activityDefinitions, activityDefinition(id: String)
    case sessions, activeSession, session(id: String), eventBatch
    case suggestions, suggestion(id: String), updateSuggestion(id: String), deleteSuggestion(id: String)
    case formLatest(formId: String), submitForm(formId: String, versionId: String)
    case healthBatch, appleHealthBatch

    public var method: HTTPMethod {
        switch self {
        case .login, .refresh, .eventBatch, .suggestions, .submitForm, .healthBatch, .appleHealthBatch: .post
        case .updateOnboarding, .updateSuggestion: .patch
        case .deleteSuggestion: .delete
        default: .get
        }
    }

    public var path: String {
        switch self {
        case .login: "auth/api/login"
        case .refresh: "auth/api/refresh"
        case .onboarding, .updateOnboarding: "users/me/onboarding"
        case .teachingContexts: "users/me/teaching-contexts"
        case .activityDefinitions: "activity-definitions"
        case .activityDefinition(let id): "activity-definitions/\(id)"
        case .sessions: "activity-sessions"
        case .activeSession: "activity-sessions/active"
        case .session(let id): "activity-sessions/\(id)"
        case .eventBatch: "activity-events/batch"
        case .suggestions: "activity-suggestions"
        case .suggestion(let id), .updateSuggestion(let id), .deleteSuggestion(let id): "activity-suggestions/\(id)"
        case .formLatest(let formId): "forms/\(formId)/last_version"
        case .submitForm(let formId, let versionId): "forms/\(formId)/versions/\(versionId)/saveresponse"
        case .healthBatch: "health-data/batch"
        case .appleHealthBatch: "health-data/apple-health/batch"
        }
    }
}

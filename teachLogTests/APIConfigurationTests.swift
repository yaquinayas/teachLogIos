import Foundation
import Testing
@testable import teachLog

struct APIConfigurationTests {
    private func values(environment: String = "debug", host: String = "http://localhost:8080/") -> [String: Any] {
        ["TEACHLOG_ENVIRONMENT": environment,
         "AUTH_BASE_URL": host, "FORMS_BASE_URL": host,
         "TRACKING_BASE_URL": host, "WEARABLE_BASE_URL": host,
         "ONBOARDING_FORM_ID": "95f48595-f408-4dcc-923a-f17c72ea843b"]
    }

    @Test func debugBundleExposesConfiguration() throws {
        let configuration = try APIConfiguration()
        #expect(configuration.authBaseURL.port == 8080)
        #expect(configuration.formsBaseURL.port == 8081)
        #expect(configuration.trackingBaseURL.port == 8082)
        #expect(configuration.wearableBaseURL.port == 8084)
        #expect(configuration.onboardingFormID.uuidString.lowercased() == "95f48595-f408-4dcc-923a-f17c72ea843b")
    }

    @Test func productionRequiresHTTPS() throws {
        #expect(throws: ConfigurationError.insecureURL("AUTH_BASE_URL")) {
            try APIConfiguration(values: values(environment: "release"))
        }
        let configuration = try APIConfiguration(values: values(environment: "release", host: "https://example.com/"))
        #expect(configuration.authBaseURL.scheme == "https")
    }

    @Test(arguments: ["PENDIENTE_URL_PRODUCCION", "$(AUTH_BASE_URL)", "file:///tmp/service", "https://user:password@example.com/", "https://example.com/?token=value"])
    func invalidURLsAreRejected(_ raw: String) {
        #expect(throws: ConfigurationError.self) {
            try APIConfiguration(values: values(host: raw))
        }
    }

    @Test func missingFormIDIsRejected() {
        var input = values()
        input.removeValue(forKey: "ONBOARDING_FORM_ID")
        #expect(throws: ConfigurationError.invalidOnboardingFormID) {
            try APIConfiguration(values: input)
        }
    }

    @Test func debugHTTPIsLimitedToConfiguredATSHost() {
        #expect(throws: ConfigurationError.insecureURL("AUTH_BASE_URL")) {
            try APIConfiguration(values: values(host: "http://example.com/"))
        }
    }
}

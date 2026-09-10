import Foundation
import Testing
@testable import teachLog

private actor SessionAuthentication: AuthenticationRepository {
    var authenticated: Bool
    init(authenticated: Bool = true) { self.authenticated = authenticated }
    func login(email: String, password: String) { authenticated = true }
    func logout() { authenticated = false }
    func hasCredentials() -> Bool { authenticated }
}

private actor SurveyRepository: OnboardingRepository {
    var completed: Bool
    var submissionCount = 0
    var patchCount = 0
    var failFirstPatch: Bool
    init(completed: Bool = false, failFirstPatch: Bool = false) {
        self.completed = completed
        self.failFirstPatch = failFirstPatch
    }
    func isCompleted() -> Bool { completed }
    func loadForm() -> OnboardingForm {
        OnboardingForm(id: UUID().uuidString, formID: UUID().uuidString, version: 2,
                       fields: [.init(id: "name", label: "Nombre", kind: .text)])
    }
    func submit(_ answers: [String: String], form: OnboardingForm, submissionID: UUID) {
        submissionCount += 1
    }
    func markCompleted() throws {
        patchCount += 1
        if failFirstPatch && patchCount == 1 { throw URLError(.notConnectedToInternet) }
        completed = true
    }
}

private actor SurveyCredentials: CredentialStore {
    func read() -> Credentials? {
        Credentials(accessToken: OnboardingTestFixtures.token, refreshToken: "test-refresh", tokenType: "Bearer", expiresIn: 3600, issuedAt: Date())
    }
    func save(_ credentials: Credentials) {}
    func clear() {}
}

private actor SurveyTransport: HTTPTransport {
    private(set) var requests: [URLRequest] = []
    func send(_ request: URLRequest) -> HTTPResponse {
        requests.append(request)
        if request.url?.path.hasSuffix("last_version") == true {
            return HTTPResponse(data: Data(#"{"id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa","form_id":"95f48595-f408-4dcc-923a-f17c72ea843b","version":7,"structure":{"components":[{"key":"name","label":"Nombre","type":"textfield","input":true}]}}"#.utf8), statusCode: 200)
        }
        return HTTPResponse(data: Data(), statusCode: 204)
    }
}

@MainActor
struct OnboardingRepositoryTests {
    @Test func submissionUsesReturnedVersionAndExactContract() async throws {
        let configuration = try APIConfiguration(values: [
            "TEACHLOG_ENVIRONMENT": "debug", "AUTH_BASE_URL": "http://localhost:8080/",
            "FORMS_BASE_URL": "http://localhost:8081/", "TRACKING_BASE_URL": "http://localhost:8082/",
            "WEARABLE_BASE_URL": "http://localhost:8084/", "ONBOARDING_FORM_ID": "95f48595-f408-4dcc-923a-f17c72ea843b"
        ])
        let transport = SurveyTransport()
        let authentication = DefaultAuthenticationRepository(store: SurveyCredentials(), transport: transport, authBaseURL: configuration.authBaseURL)
        let repository = DefaultOnboardingRepository(authentication: authentication, configuration: configuration, submissions: MemoryOnboardingSubmissions())
        let form = try await repository.loadForm()
        #expect(form.fields.first?.id == "name")
        let submissionID = UUID()
        try await repository.submit(["name": "Test"], form: form, submissionID: submissionID)
        try await repository.markCompleted()
        let requests = await transport.requests
        #expect(requests[1].url?.path == "/forms/95f48595-f408-4dcc-923a-f17c72ea843b/versions/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/saveresponse")
        let body = try BackendJSON.decoder().decode(SubmitResponseDTO.self, from: #require(requests[1].httpBody))
        #expect(body.version == 7)
        #expect(body.metadata.sessionId == "session_test")
        #expect(body.metadata.device == "ios")
        #expect(requests[2].httpMethod == "PATCH")
        #expect(requests[2].url?.port == 8082)
    }
    @Test func pendingUserCannotSkipSurvey() async {
        let model = AppSessionModel(authentication: SessionAuthentication(), onboarding: SurveyRepository())
        await model.restore()
        #expect(model.route == .onboarding)
        #expect(model.form != nil)
    }

    @Test func completedUserRestoresMain() async {
        let model = AppSessionModel(authentication: SessionAuthentication(), onboarding: SurveyRepository(completed: true))
        await model.restore()
        #expect(model.route == .main)
    }

    @Test func patchRetryDoesNotResubmitAnswers() async {
        let repository = SurveyRepository(failFirstPatch: true)
        let model = AppSessionModel(authentication: SessionAuthentication(), onboarding: repository)
        await model.restore()
        await model.submit(answers: ["name": "Test"])
        #expect(model.route == .onboarding)
        #expect(model.responseSubmitted)
        #expect(model.errorMessage != nil)
        await model.submit(answers: ["name": "Test"])
        #expect(model.route == .main)
        #expect(await repository.submissionCount == 1)
        #expect(await repository.patchCount == 2)
    }

    @Test func logoutClearsPresentationState() async {
        let authentication = SessionAuthentication()
        let model = AppSessionModel(authentication: authentication, onboarding: SurveyRepository())
        await model.restore()
        await model.logout()
        #expect(model.route == .login)
        #expect(model.form == nil)
        #expect(await authentication.hasCredentials() == false)
    }
}

import Foundation
import SwiftData
import Testing
@testable import teachLog

enum OnboardingTestFixtures {
    static let teacherID = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!
    static let formID = UUID(uuidString: "95f48595-f408-4dcc-923a-f17c72ea843b")!
    static let versionID = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
    static var token: String {
        token(email: "docente@unicauca.edu.co")
    }
    static func token(email: String?) -> String {
        var claims = ["sub": teacherID.uuidString]
        if let email { claims["email"] = email }
        let payload = try! JSONEncoder().encode(claims).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "test.\(payload).signature"
    }
    static func configuration() throws -> APIConfiguration {
        try APIConfiguration(values: [
            "TEACHLOG_ENVIRONMENT": "debug", "AUTH_BASE_URL": "http://localhost:8080/",
            "FORMS_BASE_URL": "http://localhost:8081/", "TRACKING_BASE_URL": "http://localhost:8082/",
            "WEARABLE_BASE_URL": "http://localhost:8084/", "ONBOARDING_FORM_ID": formID.uuidString
        ])
    }
    static func receipt(state: OnboardingSubmission.State, teacherID: UUID = teacherID) -> OnboardingSubmission {
        .init(teacherID: teacherID, formID: formID, versionID: versionID, submissionID: UUID(), state: state)
    }
}

actor MemoryOnboardingSubmissions: OnboardingSubmissionStore {
    private var completed: Set<UUID> = []
    func wasCompleted(teacherID: UUID) -> Bool { completed.contains(teacherID) }
    func setCompleted(_ value: Bool, teacherID: UUID) {
        if value { completed.insert(teacherID) } else { completed.remove(teacherID) }
    }
    private var entries: [String: OnboardingSubmission] = [:]
    func read(teacherID: UUID, formID: UUID) -> OnboardingSubmission? { entries["\(teacherID)/\(formID)"] }
    func save(_ submission: OnboardingSubmission) { entries["\(submission.teacherID)/\(submission.formID)"] = submission }
    func remove(teacherID: UUID, formID: UUID) { entries.removeValue(forKey: "\(teacherID)/\(formID)") }
}

private actor PersistedSurveyCredentials: CredentialStore {
    func read() -> Credentials? {
        .init(accessToken: OnboardingTestFixtures.token, refreshToken: "test", tokenType: "Bearer", expiresIn: 3600, issuedAt: Date())
    }
    func save(_ credentials: Credentials) {}
    func clear() {}
}

private actor RecoverySurveyTransport: HTTPTransport {
    var postCount = 0
    var patchCount = 0
    var failPatch = true
    let uncertainPOST: Bool
    init(uncertainPOST: Bool = false) { self.uncertainPOST = uncertainPOST }
    func allowPatch() { failPatch = false }
    func send(_ request: URLRequest) throws -> HTTPResponse {
        switch request.httpMethod {
        case "POST":
            postCount += 1
            if uncertainPOST { throw URLError(.timedOut) }
            return HTTPResponse(data: Data(), statusCode: 204)
        case "PATCH":
            patchCount += 1
            if failPatch { throw URLError(.notConnectedToInternet) }
            return HTTPResponse(data: Data(), statusCode: 204)
        default:
            let body = """
            {"teacher_id":"\(OnboardingTestFixtures.teacherID)","status":"Pending","completed_at":null,
            "created_at":"2026-09-09T12:00:00Z","updated_at":"2026-09-09T12:00:00Z"}
            """
            return HTTPResponse(data: Data(body.utf8), statusCode: 200)
        }
    }
}

struct OnboardingPersistenceTests {
    private func databaseURL() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("teachlog-tests-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("test.store")
    }

    @Test func receiptSurvivesReopeningAndDoesNotLeakAcrossUsers() async throws {
        let url = try databaseURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let receipt = OnboardingTestFixtures.receipt(state: .confirmed)
        do {
            let store = SwiftDataOnboardingSubmissionStore(modelContainer: try TeachLogPersistence.makeContainer(url: url))
            try await store.save(receipt)
        }
        let reopened = SwiftDataOnboardingSubmissionStore(modelContainer: try TeachLogPersistence.makeContainer(url: url))
        #expect(try await reopened.read(teacherID: receipt.teacherID, formID: receipt.formID) == receipt)
        #expect(try await reopened.read(teacherID: UUID(), formID: receipt.formID) == nil)
        try await reopened.remove(teacherID: UUID(), formID: receipt.formID)
        #expect(try await reopened.read(teacherID: receipt.teacherID, formID: receipt.formID) == receipt)
    }

    @Test func reopenedRepositoryRetriesOnlyPATCHAfterConfirmedPOST() async throws {
        let url = try databaseURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let configuration = try OnboardingTestFixtures.configuration()
        let transport = RecoverySurveyTransport()
        let auth = DefaultAuthenticationRepository(store: PersistedSurveyCredentials(), transport: transport, authBaseURL: configuration.authBaseURL)
        let form = OnboardingForm(id: OnboardingTestFixtures.versionID.uuidString, formID: OnboardingTestFixtures.formID.uuidString, version: 2, fields: [])
        do {
            let store = SwiftDataOnboardingSubmissionStore(modelContainer: try TeachLogPersistence.makeContainer(url: url))
            let repository = DefaultOnboardingRepository(authentication: auth, configuration: configuration, submissions: store)
            try await repository.submit([:], form: form, submissionID: UUID())
            await #expect(throws: URLError.self) { try await repository.markCompleted() }
        }
        await transport.allowPatch()
        let store = SwiftDataOnboardingSubmissionStore(modelContainer: try TeachLogPersistence.makeContainer(url: url))
        let restored = DefaultOnboardingRepository(authentication: auth, configuration: configuration, submissions: store)
        #expect(try await restored.isCompleted())
        #expect(await transport.postCount == 1)
        #expect(await transport.patchCount == 2)
        #expect(try await store.read(teacherID: OnboardingTestFixtures.teacherID, formID: OnboardingTestFixtures.formID) == nil)
    }

    @Test func uncertainPOSTDoesNotRetryOrComplete() async throws {
        let store = MemoryOnboardingSubmissions()
        let configuration = try OnboardingTestFixtures.configuration()
        let transport = RecoverySurveyTransport(uncertainPOST: true)
        let auth = DefaultAuthenticationRepository(store: PersistedSurveyCredentials(), transport: transport, authBaseURL: configuration.authBaseURL)
        let repository = DefaultOnboardingRepository(authentication: auth, configuration: configuration, submissions: store)
        let form = OnboardingForm(id: OnboardingTestFixtures.versionID.uuidString, formID: OnboardingTestFixtures.formID.uuidString, version: 2, fields: [])
        await #expect(throws: OnboardingError.self) { try await repository.submit([:], form: form, submissionID: UUID()) }
        await #expect(throws: OnboardingError.self) { try await repository.submit([:], form: form, submissionID: UUID()) }
        await #expect(throws: OnboardingError.self) { try await repository.isCompleted() }
        #expect(await transport.postCount == 1)
        #expect(await transport.patchCount == 0)
    }
}

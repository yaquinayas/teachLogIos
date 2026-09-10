import Foundation
import Testing
@testable import teachLog

private actor EditorCredentials: CredentialStore {
    func read() -> Credentials? { .init(accessToken: OnboardingTestFixtures.token, refreshToken: "fixture", tokenType: "Bearer", expiresIn: 3600, issuedAt: Date()) }
    func save(_ credentials: Credentials) {}
    func clear() {}
}
private struct EditorTransport: HTTPTransport {
    func send(_ request: URLRequest) throws -> HTTPResponse {
        let dto = try JSONDecoder().decode(EventBatchRequestDTO.self, from: request.httpBody!)
        let ids = dto.events.compactMap { if case .string(let id) = $0["event_id"] { return id }; return nil }
        return HTTPResponse(data: try JSONEncoder().encode(EventBatchResponseDTO(accepted: ids, ignored: [], rejected: [])), statusCode: 200)
    }
}
private struct EditorValidator: SessionEditActivityValidator {
    let duringValidation: @Sendable () async throws -> Void
    func validate(_ draft: SessionEditDraft, teacherID: UUID) async throws { try await duringValidation() }
}

struct SessionTimeEditorServiceTests {
    @Test(arguments: [false, true])
    func validationAndPreparationUseSameDraft(_ changeDuringValidation: Bool) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("editor-service-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: directory.appendingPathComponent("test.store")))
        let teacher = OnboardingTestFixtures.teacherID, id = UUID()
        let start = Date(timeIntervalSince1970: 1000), end = start.addingTimeInterval(100)
        let original = ActivitySession(id: id, captureMode: .live, state: .completed, startedAt: start, endedAt: end,
            segments: [], pauses: [], version: 1, teachingContextId: UUID(), teachingContext: nil)
        try await repository.importRemote(original, teacherID: teacher)
        var draft = try SessionEditDraft(session: original)
        var distribution = try draft.distribution(periodID: draft.periods[0].id)
        distribution.assignLastActivity(.init(id: UUID(), name: "Preparación"))
        try draft.confirm(distribution)
        var changed = draft
        var other = try changed.distribution(periodID: changed.periods[0].id)
        other.assignLastActivity(.init(id: UUID(), name: "Evaluación"))
        try changed.confirm(other)
        let replacement = changed
        let base = URL(string: "https://example.com")!
        let auth = DefaultAuthenticationRepository(store: EditorCredentials(), transport: EditorTransport(), authBaseURL: base)
        let validator = EditorValidator {
            if changeDuringValidation { try await repository.saveDraft(replacement, teacherID: teacher) }
        }
        let service = DefaultSessionTimeEditorService(teacherID: teacher, authentication: auth, tracking: repository,
            drafts: repository, validator: validator, sync: TrackingSyncService(repository: repository, authentication: auth, baseURL: base))
        try await service.save(draft)
        if changeDuringValidation {
            await #expect(throws: SessionEditDraftError.staleDraft) { try await service.prepare(draft) }
            #expect(try await repository.pendingEvents(teacherID: teacher, limit: 100).isEmpty)
            #expect(try await repository.session(id: id, teacherID: teacher) == original)
        } else {
            _ = try await service.prepare(draft)
            guard case .prepared(_, .pending) = try await service.open(sessionID: id) else { Issue.record("Expected pending preparation"); return }
            try await service.synchronize()
            guard case .draft(let next) = try await service.open(sessionID: id) else { Issue.record("Expected new editable draft after ACK"); return }
            #expect(next.original.segments.first?.activity == draft.periods.first?.activity)
            #expect(try await repository.pendingEvents(teacherID: teacher, limit: 100).isEmpty)
            #expect(throws: SessionEditPlanError.noChanges) { try SessionEditPlan(draft: next) }
        }
    }
}

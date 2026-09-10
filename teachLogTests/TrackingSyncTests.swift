import Foundation
import SwiftData
import Testing
@testable import teachLog

private actor TrackingCredentials: CredentialStore {
    func read() -> Credentials? {
        .init(accessToken: OnboardingTestFixtures.token, refreshToken: "test", tokenType: "Bearer", expiresIn: 3600, issuedAt: Date())
    }
    func save(_ credentials: Credentials) {}
    func clear() {}
}

private actor TrackingTransport: HTTPTransport {
    enum Mode { case timeoutThenAccepted, foreignAcknowledgement, forbidden, partial, partialRejected }
    private(set) var bodies: [Data] = []
    let mode: Mode
    init(_ mode: Mode) { self.mode = mode }
    func send(_ request: URLRequest) throws -> HTTPResponse {
        let body = request.httpBody ?? Data()
        bodies.append(body)
        if mode == .timeoutThenAccepted && bodies.count == 1 { throw URLError(.timedOut) }
        if mode == .forbidden { return HTTPResponse(data: Data(), statusCode: 403) }
        let batch = try JSONDecoder().decode(EventBatchRequestDTO.self, from: body)
        let ids = batch.events.compactMap { event -> String? in
            if case .string(let value) = event["event_id"] { return value }
            return nil
        }
        let accepted: [String]
        switch mode {
        case .foreignAcknowledgement: accepted = [UUID().uuidString]
        case .partial, .partialRejected: accepted = Array(ids.prefix(1))
        default: accepted = ids
        }
        let rejected = mode == .partialRejected ? ids.dropFirst().map { RejectedEventDTO(eventId: $0, reason: "Requires review") } : []
        return HTTPResponse(data: try JSONEncoder().encode(EventBatchResponseDTO(accepted: accepted, ignored: [], rejected: rejected)), statusCode: 200)
    }
}

struct TrackingSyncTests {
    private func repository() throws -> SwiftDataTrackingRepository {
        let schema = Schema([OnboardingSubmissionRecord.self, SessionRecord.self, ActivitySegmentRecord.self,
                             SessionPauseRecord.self, PendingEventRecord.self, DeviceStateRecord.self,
                             SessionEditDraftRecord.self, DraftActivityPeriodRecord.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return SwiftDataTrackingRepository(modelContainer: try ModelContainer(for: schema, configurations: [configuration]))
    }
    private func seed(_ repository: SwiftDataTrackingRepository) async throws {
        _ = try await repository.start(teacherID: OnboardingTestFixtures.teacherID, contextID: UUID(),
                                       activity: .init(id: UUID(), name: nil), at: Date())
    }
    private func service(_ repository: SwiftDataTrackingRepository, transport: TrackingTransport) -> TrackingSyncService {
        let baseURL = URL(string: "https://example.com/")!
        let auth = DefaultAuthenticationRepository(store: TrackingCredentials(), transport: transport, authBaseURL: baseURL)
        return TrackingSyncService(repository: repository, authentication: auth, baseURL: baseURL)
    }

    @Test func timeoutRetriesExactOriginalBatch() async throws {
        let repository = try repository()
        try await seed(repository)
        let transport = TrackingTransport(.timeoutThenAccepted)
        let service = service(repository, transport: transport)
        await #expect(throws: URLError.self) { try await service.synchronize() }
        let pending = try await repository.pendingEvents(teacherID: OnboardingTestFixtures.teacherID, limit: 100)
        #expect(pending.count == 2)
        #expect(pending.allSatisfy { $0.attemptCount == 1 })
        try await service.synchronize()
        let bodies = await transport.bodies
        #expect(bodies.count == 2)
        #expect(bodies[0] == bodies[1])
        #expect(try await repository.pendingEvents(teacherID: OnboardingTestFixtures.teacherID, limit: 100).isEmpty)
    }

    @Test(arguments: [TrackingTransport.Mode.timeoutThenAccepted, .partialRejected])
    fileprivate func preparedEditPreservesIdentityAcrossTimeoutOrRejection(_ mode: TrackingTransport.Mode) async throws {
        let repository = try repository(), teacher = OnboardingTestFixtures.teacherID
        let start = Date(timeIntervalSince1970: 1000)
        let live = try await repository.start(teacherID: teacher, contextID: UUID(), activity: .init(id: UUID(), name: nil), at: start)
        let session = try await repository.apply(.sessionCompleted, sessionID: live.id, teacherID: teacher, at: start.addingTimeInterval(100))
        let initialIDs = Set(try await repository.pendingEvents(teacherID: teacher, limit: 100).map(\.id))
        try await repository.acknowledge(teacherID: teacher, sentIDs: initialIDs, accepted: initialIDs, ignored: [], rejected: [])
        var draft = try SessionEditDraft(session: session)
        var distribution = try draft.distribution(periodID: draft.periods[0].id)
        try distribution.reduceLast(endingAt: start.addingTimeInterval(50))
        try distribution.append(activity: .init(id: UUID(), name: nil))
        try draft.confirm(distribution)
        try await repository.saveDraft(draft, teacherID: teacher)
        let receipt = try await repository.prepareDraft(sessionID: session.id, teacherID: teacher, at: start.addingTimeInterval(110))
        let transport = TrackingTransport(mode), sync = service(repository, transport: transport)
        if mode == .timeoutThenAccepted {
            await #expect(throws: URLError.self) { try await sync.synchronize() }
            #expect(try await repository.pendingEvents(teacherID: teacher, limit: 100).map(\.id) == receipt.eventIDs)
            try await sync.synchronize()
            let bodies = await transport.bodies
            #expect(bodies.count == 2 && bodies[0] == bodies[1])
        } else {
            try await sync.synchronize()
            #expect(try await repository.syncState(sessionID: session.id, teacherID: teacher) == .error)
            try await sync.synchronize()
            #expect(await transport.bodies.count == 1)
        }
        #expect(try await repository.pendingEvents(teacherID: teacher, limit: 100).isEmpty)
        #expect(try await repository.prepareDraft(sessionID: session.id, teacherID: teacher, at: Date()) == receipt)
    }

    @Test func unrelatedAcknowledgementConfirmsNothing() async throws {
        let repository = try repository()
        try await seed(repository)
        let service = service(repository, transport: TrackingTransport(.foreignAcknowledgement))
        await #expect(throws: TrackingError.invalidAcknowledgement) { try await service.synchronize() }
        #expect(try await repository.pendingEvents(teacherID: OnboardingTestFixtures.teacherID, limit: 100).count == 2)
    }

    @Test func absentIDRemainsPendingAfterPartial200() async throws {
        let repository = try repository()
        try await seed(repository)
        let service = service(repository, transport: TrackingTransport(.partial))
        try await service.synchronize()
        #expect(try await repository.pendingEvents(teacherID: OnboardingTestFixtures.teacherID, limit: 100).map(\.sequenceNumber) == [2])
    }

    @Test func forbiddenStopsWithoutAutomaticRetry() async throws {
        let repository = try repository()
        try await seed(repository)
        let transport = TrackingTransport(.forbidden)
        let service = service(repository, transport: transport)
        await #expect(throws: HTTPError.status(403)) { try await service.synchronize() }
        try await service.synchronize()
        #expect(await transport.bodies.count == 1)
    }
}

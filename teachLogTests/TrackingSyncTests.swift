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
    enum Mode { case accepted, timeoutThenAccepted, foreignAcknowledgement, forbidden, partial, noneAccepted, partialRejected }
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
        case .noneAccepted: accepted = []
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
                             RetrospectiveDraftRecord.self, RetrospectivePeriodRecord.self, SessionEditDraftRecord.self, DraftActivityPeriodRecord.self])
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

    @Test func ordinaryBatchesDrainWhileResponsesMakeProgress() async throws {
        let repository = try repository(), teacher = OnboardingTestFixtures.teacherID
        let start = Date(timeIntervalSince1970: 1000)
        for index in 0..<17 {
            let date = start.addingTimeInterval(Double(index * 10))
            let live = try await repository.start(teacherID: teacher, contextID: UUID(),
                activity: .init(id: UUID(), name: nil), at: date)
            _ = try await repository.apply(.sessionCompleted, sessionID: live.id, teacherID: teacher, at: date.addingTimeInterval(1))
        }
        let transport = TrackingTransport(.accepted)
        let sync = service(repository, transport: transport)
        try await sync.synchronize()
        let bodies = await transport.bodies
        #expect(bodies.count == 2)
        #expect(try JSONDecoder().decode(EventBatchRequestDTO.self, from: bodies[0]).events.count == 50)
        #expect(try JSONDecoder().decode(EventBatchRequestDTO.self, from: bodies[1]).events.count == 1)
        #expect(try await repository.pendingEvents(teacherID: teacher, limit: 100).isEmpty)
    }

    @Test func pendingEventsAreOrderedByOccurrenceThenSequence() async throws {
        let repository = try repository(), teacher = OnboardingTestFixtures.teacherID
        for start in [Date(timeIntervalSince1970: 2_000), Date(timeIntervalSince1970: 1_000)] {
            let session = try await repository.start(teacherID: teacher, contextID: UUID(),
                activity: .init(id: UUID(), name: nil), at: start)
            _ = try await repository.apply(.sessionCompleted, sessionID: session.id,
                teacherID: teacher, at: start.addingTimeInterval(1))
        }
        #expect(try await repository.pendingEvents(teacherID: teacher, limit: 100).map(\.sequenceNumber) == [4, 5, 6, 1, 2, 3])
    }

    @Test func preparedBatchIsSeparateAndPartialAcknowledgementConfirmsNone() async throws {
        let repository = try repository(), teacher = OnboardingTestFixtures.teacherID
        let start = Date(timeIntervalSince1970: 1000)
        let live = try await repository.start(teacherID: teacher, contextID: UUID(), activity: .init(id: UUID(), name: nil), at: start)
        let completed = try await repository.apply(.sessionCompleted, sessionID: live.id, teacherID: teacher, at: start.addingTimeInterval(600))
        var draft = try SessionEditDraft(session: completed)
        var distribution = try draft.distribution(periodID: draft.periods[0].id)
        try distribution.reduceLast(endingAt: start.addingTimeInterval(300))
        try distribution.append(activity: .init(id: UUID(), name: nil))
        try draft.confirm(distribution)
        try await repository.saveDraft(draft, teacherID: teacher)
        let receipt = try await repository.prepareDraft(sessionID: live.id, teacherID: teacher, at: start.addingTimeInterval(601))
        let first = try await repository.nextBatch(teacherID: teacher)
        #expect(first.count == 3)
        let firstIDs = Set(first.map(\.id))
        try await repository.acknowledge(teacherID: teacher, sentIDs: firstIDs, accepted: firstIDs, ignored: [], rejected: [])
        #expect(try await repository.nextBatch(teacherID: teacher).map(\.id) == receipt.eventIDs)
        let transport = TrackingTransport(.partial), sync = service(repository, transport: transport)
        try await sync.synchronize()
        #expect(try await repository.nextBatch(teacherID: teacher).map(\.id) == receipt.eventIDs)
        try await sync.synchronize()
        let bodies = await transport.bodies
        #expect(bodies.count == 2 && bodies[0] == bodies[1])
    }

    @Test func oversizedPreparationPreservesOriginalAndDraft() async throws {
        let repository = try repository(), teacher = OnboardingTestFixtures.teacherID
        let start = Date(timeIntervalSince1970: 1000)
        let live = try await repository.start(teacherID: teacher, contextID: UUID(), activity: .init(id: UUID(), name: nil), at: start)
        let original = try await repository.apply(.sessionCompleted, sessionID: live.id, teacherID: teacher, at: start.addingTimeInterval(102))
        var periods: [DraftActivityPeriod] = []
        for index in 0..<51 {
            let id: UUID = index == 0 ? original.segments[0].id : UUID()
            let begin = start.addingTimeInterval(Double(index) * 2)
            let end = begin.addingTimeInterval(2)
            periods.append(DraftActivityPeriod(id: id, activity: original.segments[0].activity, startedAt: begin, endedAt: end))
        }
        let draft = try SessionEditDraft(restoring: original, periods: periods)
        try await repository.saveDraft(draft, teacherID: teacher)
        await #expect(throws: TrackingError.batchTooLarge) {
            try await repository.prepareDraft(sessionID: live.id, teacherID: teacher, at: start.addingTimeInterval(103))
        }
        #expect(try await repository.session(id: live.id, teacherID: teacher) == original)
        #expect(try await repository.loadDraft(sessionID: live.id, teacherID: teacher)?.periods == periods)
        #expect(try await repository.pendingEvents(teacherID: teacher, limit: 100).count == 3)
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
        let session = try await repository.apply(.sessionCompleted, sessionID: live.id, teacherID: teacher, at: start.addingTimeInterval(600))
        let initialIDs = Set(try await repository.pendingEvents(teacherID: teacher, limit: 100).map(\.id))
        try await repository.acknowledge(teacherID: teacher, sentIDs: initialIDs, accepted: initialIDs, ignored: [], rejected: [])
        var draft = try SessionEditDraft(session: session)
        var distribution = try draft.distribution(periodID: draft.periods[0].id)
        try distribution.reduceLast(endingAt: start.addingTimeInterval(300))
        try distribution.append(activity: .init(id: UUID(), name: nil))
        try draft.confirm(distribution)
        try await repository.saveDraft(draft, teacherID: teacher)
        let receipt = try await repository.prepareDraft(sessionID: session.id, teacherID: teacher, at: start.addingTimeInterval(610))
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

    @Test func responseWithoutAcknowledgementsStopsAndLeavesBatchPending() async throws {
        let repository = try repository()
        try await seed(repository)
        let transport = TrackingTransport(.noneAccepted)
        let service = service(repository, transport: transport)
        try await service.synchronize()
        #expect(await transport.bodies.count == 1)
        #expect(try await repository.pendingEvents(teacherID: OnboardingTestFixtures.teacherID, limit: 100).map(\.sequenceNumber) == [1, 2])
    }

    @Test func mismatchedAuthenticatedTeacherSendsNothing() async throws {
        let repository = try repository()
        try await seed(repository)
        let transport = TrackingTransport(.accepted)
        try await service(repository, transport: transport).synchronize(teacherID: UUID())
        #expect(await transport.bodies.isEmpty)
        #expect(try await repository.pendingEvents(teacherID: OnboardingTestFixtures.teacherID, limit: 100).count == 2)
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

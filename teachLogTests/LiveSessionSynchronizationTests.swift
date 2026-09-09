import Foundation
import Testing
@testable import teachLog

private actor LiveSyncCredentials: CredentialStore {
    func read() -> Credentials? {
        .init(accessToken: OnboardingTestFixtures.token, refreshToken: "fixture", tokenType: "Bearer", expiresIn: 3600, issuedAt: Date())
    }
    func save(_ credentials: Credentials) {}
    func clear() {}
}

private actor LiveSyncTransport: HTTPTransport {
    private(set) var sentIDs: [String] = []
    func send(_ request: URLRequest) throws -> HTTPResponse {
        let batch = try JSONDecoder().decode(EventBatchRequestDTO.self, from: request.httpBody ?? Data())
        let ids = batch.events.compactMap { event -> String? in
            if case .string(let id) = event["event_id"] { return id }; return nil
        }
        sentIDs += ids
        return HTTPResponse(data: try JSONEncoder().encode(EventBatchResponseDTO(accepted: ids, ignored: [], rejected: [])), statusCode: 200)
    }
}

private struct LiveSyncRemote: RemoteSessions {
    func active() async throws -> ActivitySession? { nil }
    func detail(id: UUID) async throws -> ActivitySession { throw TrackingError.sessionNotFound }
}

struct LiveSessionSynchronizationTests {
    @Test func startWithoutCachedContextCreatesNeitherSessionNorEvents() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("live-empty-cache-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let container = try TeachLogPersistence.makeContainer(url: directory.appendingPathComponent("test.store"))
        let repository = SwiftDataTrackingRepository(modelContainer: container)
        let transport = LiveSyncTransport()
        let baseURL = URL(string: "https://example.com")!
        let authentication = DefaultAuthenticationRepository(store: LiveSyncCredentials(), transport: transport, authBaseURL: baseURL)
        let teacher = try await authentication.teacherID()
        let coordinator = TrackingSyncService(repository: repository, authentication: authentication, baseURL: baseURL)
        let service = DefaultLiveSessionService(teacherID: teacher, authentication: authentication,
            tracking: repository, cache: SwiftDataCatalogCache(modelContainer: container), remote: LiveSyncRemote(), sync: coordinator)
        let context = UUID()
        let activity = ActivityDefinition(id: UUID(), code: "PREP", name: "Preparación", description: nil,
            isActive: true, teachingContextId: context, model: nil, category: nil)
        await #expect(throws: LiveSessionError.invalidSelection) {
            try await service.start(contextID: context, activity: activity)
        }
        #expect(try await repository.activeSession(teacherID: teacher) == nil)
        #expect(try await repository.pendingEvents(teacherID: teacher, limit: 100).isEmpty)
        #expect(await transport.sentIDs.isEmpty)
    }

    @Test func serviceRecoversWhenEveryEventWasSynchronizing() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("live-sync-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let container = try TeachLogPersistence.makeContainer(url: directory.appendingPathComponent("test.store"))
        let repository = SwiftDataTrackingRepository(modelContainer: container)
        let transport = LiveSyncTransport()
        let baseURL = URL(string: "https://example.com")!
        let authentication = DefaultAuthenticationRepository(store: LiveSyncCredentials(), transport: transport, authBaseURL: baseURL)
        let teacher = try await authentication.teacherID()
        let session = try await repository.start(teacherID: teacher, contextID: UUID(), activity: .init(id: UUID(), name: "Preparación"), at: Date())
        let events = try await repository.pendingEvents(teacherID: teacher, limit: 100)
        try await repository.beginAttempt(teacherID: teacher, eventIDs: Set(events.map(\.id)), at: Date())
        #expect(try await repository.pendingEvents(teacherID: teacher, limit: 100).isEmpty)
        #expect(try await repository.syncState(sessionID: session.id, teacherID: teacher) == .syncing)
        let coordinator = TrackingSyncService(repository: repository, authentication: authentication, baseURL: baseURL)
        let service = DefaultLiveSessionService(teacherID: teacher, authentication: authentication,
            tracking: repository, cache: SwiftDataCatalogCache(modelContainer: container), remote: LiveSyncRemote(), sync: coordinator)
        try await service.synchronize()
        #expect(await transport.sentIDs == events.map { $0.id.uuidString })
        #expect(try await repository.syncState(sessionID: session.id, teacherID: teacher) == .synced)
        #expect(try await repository.activeSession(teacherID: teacher) == session)
    }
}

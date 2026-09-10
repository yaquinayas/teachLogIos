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
    func active() async throws -> RemoteSessionSnapshot? { nil }
    func detail(id: UUID) async throws -> RemoteSessionSnapshot { throw TrackingError.sessionNotFound }
}

struct LiveSessionSynchronizationTests {
    @Test func acknowledgedLocalSessionReceivesRemoteCompletion() async throws {
        struct Remote: RemoteSessions {
            let snapshot: RemoteSessionSnapshot
            func active() async throws -> RemoteSessionSnapshot? { nil }
            func detail(id: UUID) async throws -> RemoteSessionSnapshot {
                #expect(id == snapshot.session.id)
                return snapshot
            }
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("local-reconcile-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let container = try TeachLogPersistence.makeContainer(url: directory.appendingPathComponent("test.store"))
        let repository = SwiftDataTrackingRepository(modelContainer: container)
        let base = URL(string: "https://example.com")!
        let auth = DefaultAuthenticationRepository(store: LiveSyncCredentials(), transport: LiveSyncTransport(), authBaseURL: base)
        let teacher = try await auth.teacherID(), start = Date(timeIntervalSince1970: 1_789_000_000)
        let local = try await repository.start(teacherID: teacher, contextID: UUID(), activity: .init(id: UUID(), name: "Preparación"), at: start)
        let ids = Set(try await repository.pendingEvents(teacherID: teacher, limit: 100).map(\.id))
        let completed = ActivitySession(id: local.id, captureMode: .live, state: .completed, startedAt: start,
            endedAt: start.addingTimeInterval(60), segments: [], pauses: [], version: 3,
            teachingContextId: local.teachingContextId, teachingContext: nil)
        let service = DefaultLiveSessionService(teacherID: teacher, authentication: auth, tracking: repository,
            cache: SwiftDataCatalogCache(modelContainer: container),
            remote: Remote(snapshot: .init(session: completed, teacherID: teacher, recordedEventIDs: ids)),
            sync: TrackingSyncService(repository: repository, authentication: auth, baseURL: base))
        try await service.synchronize()
        #expect(try await repository.session(id: local.id, teacherID: teacher).version == nil)
        try await service.refreshRemote()
        #expect(try await repository.session(id: local.id, teacherID: teacher) == completed)
        #expect(try await repository.activeSession(teacherID: teacher) == nil)
        #expect(try await repository.syncState(sessionID: local.id, teacherID: teacher) == .synced)
    }

    @Test(arguments: [false, true])
    func remoteCompletionUpdatesImportedSessionButPreservesLocalEdits(_ edited: Bool) async throws {
        struct Remote: RemoteSessions {
            let completed: ActivitySession
            let teacherID: UUID
            func active() async throws -> RemoteSessionSnapshot? { nil }
            func detail(id: UUID) async throws -> RemoteSessionSnapshot {
                .init(session: completed, teacherID: teacherID, recordedEventIDs: [])
            }
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("live-reconcile-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let container = try TeachLogPersistence.makeContainer(url: directory.appendingPathComponent("test.store"))
        let repository = SwiftDataTrackingRepository(modelContainer: container)
        let base = URL(string: "https://example.com")!
        let auth = DefaultAuthenticationRepository(store: LiveSyncCredentials(), transport: LiveSyncTransport(), authBaseURL: base)
        let teacher = try await auth.teacherID(), id = UUID(), context = UUID()
        let start = Date(timeIntervalSince1970: 1_789_000_000)
        let original = ActivitySession(id: id, captureMode: .live, state: .started, startedAt: start,
            endedAt: nil, segments: [], pauses: [], version: 2, teachingContextId: context, teachingContext: nil)
        try await repository.importRemote(original, teacherID: teacher)
        if edited { _ = try await repository.apply(.sessionPaused, sessionID: id, teacherID: teacher, at: start.addingTimeInterval(30)) }
        let completed = ActivitySession(id: id, captureMode: .live, state: .completed, startedAt: start,
            endedAt: start.addingTimeInterval(60), segments: [], pauses: [], version: 3, teachingContextId: context, teachingContext: nil)
        let before = try await repository.pendingEvents(teacherID: teacher, limit: 100)
        let service = DefaultLiveSessionService(teacherID: teacher, authentication: auth, tracking: repository,
            cache: SwiftDataCatalogCache(modelContainer: container), remote: Remote(completed: completed, teacherID: teacher),
            sync: TrackingSyncService(repository: repository, authentication: auth, baseURL: base))
        try await service.refreshRemote()
        let result = try await repository.session(id: id, teacherID: teacher)
        #expect(result.state == (edited ? .paused : .completed))
        #expect(result.version == (edited ? 2 : 3))
        #expect(try await repository.pendingEvents(teacherID: teacher, limit: 100) == before)
        if !edited { #expect(try await repository.activeSession(teacherID: teacher) == nil) }
    }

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

extension LiveSessionSynchronizationTests {
    @Test func recoveredCompletionUsesChosenTimeAndFailedReconciliationKeepsSession() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let container = try TeachLogPersistence.makeContainer(url: directory.appendingPathComponent("test.store"))
        let repository = SwiftDataTrackingRepository(modelContainer: container)
        let base = URL(string: "https://example.com")!
        let auth = DefaultAuthenticationRepository(store: LiveSyncCredentials(), transport: LiveSyncTransport(), authBaseURL: base)
        let teacher = try await auth.teacherID(), start = Date().addingTimeInterval(-18000)
        let original = try await repository.start(teacherID: teacher, contextID: UUID(), activity: .init(id: UUID(), name: nil), at: start)
        let ids = Set(try await repository.pendingEvents(teacherID: teacher, limit: 50).map(\.id))
        try await repository.beginAttempt(teacherID: teacher, eventIDs: ids, at: Date())
        try await repository.finishAttempt(teacherID: teacher, eventIDs: ids, functionalError: false)
        let service = DefaultLiveSessionService(teacherID: teacher, authentication: auth, tracking: repository,
            cache: SwiftDataCatalogCache(modelContainer: container), remote: LiveSyncRemote(),
            sync: TrackingSyncService(repository: repository, authentication: auth, baseURL: base))
        await #expect(throws: TrackingError.sessionNotFound) { try await service.discardRecovered() }
        #expect(try await repository.activeSession(teacherID: teacher)?.id == original.id)
        let end = start.addingTimeInterval(3600)
        #expect(try await service.completeRecovered(at: end) == original.id)
        let completed = try await repository.session(id: original.id, teacherID: teacher)
        #expect(completed.endedAt == end && completed.state == .completed)
        #expect(completed.activeDuration(at: Date()) == 3600)
    }
}

extension LiveSessionSynchronizationTests {
    @Test func attemptedRecoveryDiscardsByCancellationOnlyAfterRemoteConfirmation() async throws {
        struct Remote: RemoteSessions {
            let value: RemoteSessionSnapshot
            func active() async throws -> RemoteSessionSnapshot? { value }
            func detail(id: UUID) async throws -> RemoteSessionSnapshot { value }
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let container = try TeachLogPersistence.makeContainer(url: directory.appendingPathComponent("test.store"))
        let repository = SwiftDataTrackingRepository(modelContainer: container), base = URL(string: "https://example.com")!
        let auth = DefaultAuthenticationRepository(store: LiveSyncCredentials(), transport: LiveSyncTransport(), authBaseURL: base)
        let teacher = try await auth.teacherID()
        let session = try await repository.start(teacherID: teacher, contextID: UUID(), activity: .init(id: UUID(), name: nil), at: Date().addingTimeInterval(-18000))
        let ids = Set(try await repository.pendingEvents(teacherID: teacher, limit: 50).map(\.id))
        try await repository.beginAttempt(teacherID: teacher, eventIDs: ids, at: Date())
        try await repository.finishAttempt(teacherID: teacher, eventIDs: ids, functionalError: false)
        let service = DefaultLiveSessionService(teacherID: teacher, authentication: auth, tracking: repository,
            cache: SwiftDataCatalogCache(modelContainer: container), remote: Remote(value: .init(session: session, teacherID: teacher, recordedEventIDs: ids)),
            sync: TrackingSyncService(repository: repository, authentication: auth, baseURL: base))
        try await service.discardRecovered()
        #expect(try await repository.session(id: session.id, teacherID: teacher).state == .cancelled)
        let events = try await repository.pendingEvents(teacherID: teacher, limit: 50)
        #expect(Set(events.prefix(2).map(\.id)) == ids)
        #expect(events.last?.payload.contractName == "SessionCancelled")
    }
}

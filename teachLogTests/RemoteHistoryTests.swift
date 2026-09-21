import Foundation
import Testing
@testable import teachLog

private actor HistoryCredentials: CredentialStore {
    func read() -> Credentials? {
        .init(accessToken: OnboardingTestFixtures.token, refreshToken: "test", tokenType: "Bearer", expiresIn: 3600, issuedAt: Date())
    }
    func save(_ credentials: Credentials) {}
    func clear() {}
}

private actor HistoryTransport: HTTPTransport {
    let id = UUID()
    let duplicate: Bool
    let eventIDs: [String]
    let detailTeacherID: UUID
    private(set) var requests: [URLRequest] = []
    init(duplicate: Bool = false, eventIDs: [String] = [UUID().uuidString, UUID().uuidString],
         detailTeacherID: UUID = OnboardingTestFixtures.teacherID) {
        self.duplicate = duplicate; self.eventIDs = eventIDs; self.detailTeacherID = detailTeacherID
    }
    func send(_ request: URLRequest) throws -> HTTPResponse {
        requests.append(request)
        if request.url?.path == "/activity-sessions" {
            let ids = duplicate ? [id, id] : [id]
            return HTTPResponse(data: try JSONEncoder().encode(ids.map { ["id": $0.uuidString] }), statusCode: 200)
        }
        let start = "2026-09-09T12:00:00Z", end = "2026-09-09T12:01:00Z"
        let dto = ActivitySessionDetailDTO(id: id.uuidString, teacherId: detailTeacherID.uuidString,
            teachingContextId: UUID().uuidString, period: nil, course: nil, group: nil,
            state: "Completed", captureMode: "LIVE", startedAt: start, endedAt: end, version: 2,
            segments: [], events: [
                .init(id: eventIDs[0], deviceId: UUID().uuidString, sequenceNumber: 1, eventType: "SessionStarted", occurredAt: start, payload: [:]),
                .init(id: eventIDs[1], deviceId: UUID().uuidString, sequenceNumber: 2, eventType: "SessionCompleted", occurredAt: end, payload: [:])])
        return HTTPResponse(data: try JSONEncoder().encode(dto), statusCode: 200)
    }
}

private actor RetryingHistoryLoader: HistoryPageLoader {
    private(set) var offsets: [Int] = []
    func load(limit: Int, offset: Int) throws -> Int {
        offsets.append(offset)
        if offsets.count == 1 { return limit }
        if offsets.count == 2 { throw URLError(.notConnectedToInternet) }
        return 0
    }
}

private actor InconsistentHistoryLoader: HistoryPageLoader {
    func load(limit: Int, offset: Int) throws -> Int { throw TrackingError.invalidStoredData }
}

struct RemoteHistoryTests {
    @Test func detailPreservesEventEvidenceAndRejectsInvalidIdentities() async throws {
        let ids = [UUID(), UUID()]
        let transport = HistoryTransport(eventIDs: ids.map(\.uuidString))
        let snapshot = try await remote(transport).detail(id: transport.id)
        #expect(snapshot.recordedEventIDs == Set(ids))
        #expect(snapshot.teacherID == OnboardingTestFixtures.teacherID)
        #expect(snapshot.session.id == transport.id)
        for invalidIDs in [[ids[0].uuidString, ids[0].uuidString.lowercased()], ["invalid", ids[1].uuidString]] {
            let invalid = HistoryTransport(eventIDs: invalidIDs)
            await #expect(throws: TrackingError.invalidStoredData) {
                try await remote(invalid).detail(id: invalid.id)
            }
        }
    }

    @Test func foreignTeacherInDetailIsDataErrorNotAuthenticationLoss() async {
        let transport = HistoryTransport(detailTeacherID: UUID())
        await #expect(throws: TrackingError.invalidStoredData) {
            try await remote(transport).detail(id: transport.id)
        }
    }

    private func remote(_ transport: HistoryTransport) -> DefaultRemoteSessionRepository {
        let base = URL(string: "https://example.com")!
        let auth = DefaultAuthenticationRepository(store: HistoryCredentials(), transport: transport, authBaseURL: base)
        return DefaultRemoteSessionRepository(authentication: auth, baseURL: base, teacherID: OnboardingTestFixtures.teacherID)
    }

    @Test func loadsDirectArrayAndPersistsDetailWithoutOutbox() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("remote-history-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: directory.appendingPathComponent("test.store")))
        let transport = HistoryTransport()
        let teacher = OnboardingTestFixtures.teacherID
        let loader = DefaultHistoryPageLoader(remote: remote(transport), local: repository, teacherID: teacher)
        #expect(try await loader.load(limit: 20, offset: 40) == 1)
        let requests = await transport.requests
        let url = try #require(requests.first?.url)
        let query = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(query.first { $0.name == "offset" }?.value == "40")
        #expect(query.first { $0.name == "limit" }?.value == "20")
        #expect(query.count == 2)
        #expect(requests.count == 2)
        let sessions = try await repository.recentSessions(teacherID: teacher, limit: 20)
        #expect(sessions.count == 1)
        #expect(sessions.first?.state == .completed)
        #expect(sessions.first?.activeDuration(at: Date()) == 60)
        #expect(try await repository.pendingEvents(teacherID: teacher, limit: 100).isEmpty)
    }

    @Test func rejectsDuplicateIDsBeforeFetchingDetails() async throws {
        let transport = HistoryTransport(duplicate: true)
        await #expect(throws: HTTPError.invalidResponse) { try await remote(transport).page(limit: 20, offset: 0) }
        #expect(await transport.requests.count == 1)
    }

    @Test func invalidPaginationDoesNotSendRequests() async throws {
        let transport = HistoryTransport()
        await #expect(throws: SessionHistoryError.invalidPagination) { try await remote(transport).page(limit: 101, offset: 0) }
        await #expect(throws: SessionHistoryError.invalidPagination) { try await remote(transport).page(limit: 20, offset: -1) }
        #expect(await transport.requests.isEmpty)
    }

    @Test func limitsFiltersToDatesAndPagination() async throws {
        let transport = HistoryTransport()
        let from = Date(timeIntervalSince1970: 1_789_000_000), to = from.addingTimeInterval(3600)
        let filter = SessionHistoryFilter(startedFrom: from, startedTo: to)
        _ = try await remote(transport).page(limit: 20, offset: 40, filter: filter)
        let request = try #require(await transport.requests.first)
        let url = try #require(request.url)
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let query = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        #expect(Set(query.keys) == ["limit", "offset", "started_from", "started_to"])
        for (key, expected) in [("started_from", from), ("started_to", to)] {
            let value = try #require(query[key])
            #expect(value.hasSuffix("Z"))
            #expect(try BackendJSON.decoder().decode(Date.self, from: JSONEncoder().encode(value)) == expected)
        }
    }

    @Test func invalidDateRangesDoNotSendRequests() async throws {
        let transport = HistoryTransport()
        for filter in [SessionHistoryFilter(startedFrom: Date(timeIntervalSince1970: 2), startedTo: Date(timeIntervalSince1970: 1)),
                       SessionHistoryFilter(startedFrom: Date(timeIntervalSince1970: .infinity))] {
            await #expect(throws: SessionHistoryError.invalidDateRange) {
                try await remote(transport).page(limit: 20, offset: 0, filter: filter)
            }
        }
        #expect(await transport.requests.isEmpty)
    }

    @MainActor @Test func networkFailureKeepsLocalDataAndRetriesSameOffset() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("history-retry-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: directory.appendingPathComponent("test.store")))
        let teacher = UUID()
        let session = try await repository.start(teacherID: teacher, contextID: UUID(), activity: .init(id: UUID(), name: "Local"), at: Date())
        let loader = RetryingHistoryLoader()
        let model = HistoryViewModel(repository: repository, teacherID: teacher, pageLoader: loader)
        await model.load()
        #expect(model.hasMore)
        await model.load(more: true)
        #expect(model.errorMessage != nil)
        #expect(model.sessions.map(\.id) == [session.id])
        await model.load(more: true)
        #expect(await loader.offsets == [0, 20, 20])
        #expect(!model.hasMore)
        #expect(model.errorMessage == nil)
    }

    @MainActor @Test func inconsistentRemoteSessionKeepsAuthenticatedHistoryAvailable() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("history-owner-mismatch-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(
            url: directory.appendingPathComponent("test.store")
        ))
        let teacher = UUID()
        let session = try await repository.start(
            teacherID: teacher,
            contextID: UUID(),
            activity: .init(id: UUID(), name: "Local"),
            at: Date()
        )
        let model = HistoryViewModel(repository: repository, teacherID: teacher, pageLoader: InconsistentHistoryLoader())
        var authenticationLost = false
        model.onAuthenticationLost = { authenticationLost = true }

        await model.load()

        #expect(!authenticationLost)
        #expect(model.errorMessage != nil)
        #expect(model.sessions.map(\.id) == [session.id])
    }
}

import Foundation
import Testing
@testable import teachLog

struct SessionConflictTests {
    private func date(_ value: Double) -> Date { Date(timeIntervalSince1970: value) }
    private func session(_ start: Double, _ end: Double?, state: SessionState = .completed) -> ActivitySession {
        .init(id: UUID(), captureMode: .live, state: state, startedAt: date(start), endedAt: end.map(date),
              segments: [], pauses: [], version: nil, teachingContextId: UUID(), teachingContext: nil)
    }
    @Test func detectsCrossingEnclosingAndContainedIntervalsButNotTouchingEdges() throws {
        let crossing = session(0, 25), enclosing = session(0, 100), contained = session(22, 28)
        let conflicts = try SessionConflictDetector.conflicts(startedAt: date(20), endedAt: date(30), excluding: nil,
            sessions: [session(0, 20), session(30, 40), crossing, enclosing, contained])
        #expect(conflicts.map(\.id) == [crossing.id, enclosing.id, contained.id])
    }
    @Test func excludesEditedAndCancelledSessionsButKeepsOpenAndPausedSessions() throws {
        let edited = session(0, 100), open = session(0, nil, state: .started), paused = session(5, nil, state: .paused)
        let conflicts = try SessionConflictDetector.conflicts(startedAt: date(20), endedAt: date(30), excluding: edited.id,
            sessions: [edited, session(0, 100, state: .cancelled), open, paused, session(40, nil, state: .started)])
        #expect(conflicts.map(\.id) == [open.id, paused.id])
    }
    @Test func invalidDataCannotCertifyAbsenceOfConflicts() {
        #expect(throws: SessionConflictError.invalidRange) {
            try SessionConflictDetector.conflicts(startedAt: date(30), endedAt: date(20), excluding: nil, sessions: [])
        }
        #expect(throws: SessionConflictError.invalidSession) {
            try SessionConflictDetector.conflicts(startedAt: date(20), endedAt: date(30), excluding: nil, sessions: [session(0, nil)])
        }
        #expect(!SessionConflictReport(sessions: [], remoteVerified: false).canProceed)
        #expect(SessionConflictReport(sessions: [], remoteVerified: false, offlineCommitAllowed: true).canProceed)
    }
}

private actor ConflictCredentials: CredentialStore {
    func read() -> Credentials? {
        .init(accessToken: OnboardingTestFixtures.token, refreshToken: "test", tokenType: "Bearer", expiresIn: 3600, issuedAt: Date())
    }
    func save(_ credentials: Credentials) {}
    func clear() {}
}
private actor ConflictTransport: HTTPTransport {
    func send(_ request: URLRequest) throws -> HTTPResponse { throw URLError(.notConnectedToInternet) }
}
private actor ConflictPages: SessionHistoryRemote {
    let pages: [[RemoteSessionSnapshot]]
    let failSecond: Bool
    var offsets: [Int] = []
    var hasLowerBound = false
    init(pages: [[RemoteSessionSnapshot]], failSecond: Bool) { self.pages = pages; self.failSecond = failSecond }
    func page(limit: Int, offset: Int, filter: SessionHistoryFilter) throws -> [RemoteSessionSnapshot] {
        offsets.append(offset); hasLowerBound = hasLowerBound || filter.startedFrom != nil
        if failSecond && offset > 0 { throw URLError(.notConnectedToInternet) }
        return pages[offset / 50]
    }
}
extension SessionConflictTests {
    @Test(arguments: [false, true])
    func remotePaginationIncludesEarlierSessionsAndNeverCertifiesFailedRead(failSecond: Bool) async throws {
        let teacher = OnboardingTestFixtures.teacherID
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: directory.appendingPathComponent("test.store")))
        let local = session(21, 23)
        try await repository.importRemote(local, teacherID: teacher)
        let firstPage = (0..<50).map { _ in RemoteSessionSnapshot(session: session(0, 10), teacherID: teacher, recordedEventIDs: []) }
        let crossing = session(0, 25)
        let remote = ConflictPages(pages: [firstPage, [.init(session: crossing, teacherID: teacher, recordedEventIDs: [])]], failSecond: failSecond)
        let auth = DefaultAuthenticationRepository(store: ConflictCredentials(), transport: ConflictTransport(), authBaseURL: URL(string: "https://example.com")!)
        let service = DefaultSessionConflictService(teacherID: teacher, authentication: auth, tracking: repository, remote: remote)
        let report = try await service.check(startedAt: date(20), endedAt: date(30), excluding: nil)
        #expect(report.remoteVerified == !failSecond)
        #expect(report.offlineCommitAllowed == failSecond)
        #expect(report.sessions.contains { $0.id == local.id })
        #expect(report.sessions.contains { $0.id == crossing.id } == !failSecond)
        #expect(await remote.offsets == [0, 50])
        #expect(await remote.hasLowerBound == false)
        #expect(!report.canProceed)
        #expect(try await repository.pendingEvents(teacherID: teacher, limit: 50).isEmpty)
    }
}

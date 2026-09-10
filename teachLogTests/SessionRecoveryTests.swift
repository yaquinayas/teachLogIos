import Foundation
import Testing
@testable import teachLog

struct SessionRecoveryTests {
    @Test func thresholdUsesPersistedStartAndNeverCompletesAutomatically() {
        let start = Date(timeIntervalSince1970: 1000)
        let session = ActivitySession(id: UUID(), captureMode: .live, state: .paused, startedAt: start, endedAt: nil,
            segments: [], pauses: [], version: nil, teachingContextId: UUID(), teachingContext: nil)
        #expect(!SessionRecoveryPolicy.requiresRecovery(session, at: start.addingTimeInterval(14399)))
        #expect(SessionRecoveryPolicy.requiresRecovery(session, at: start.addingTimeInterval(14400)))
        #expect(session.state == .paused && session.endedAt == nil)
    }
    @Test(arguments: [false, true])
    func physicalDiscardRequiresNoAttemptEvenAfterTimeout(attempted: Bool) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: directory.appendingPathComponent("test.store")))
        let teacher = UUID()
        let session = try await repository.start(teacherID: teacher, contextID: UUID(), activity: .init(id: UUID(), name: nil), at: Date().addingTimeInterval(-18000))
        let ids = Set(try await repository.pendingEvents(teacherID: teacher, limit: 50).map(\.id))
        if attempted {
            try await repository.beginAttempt(teacherID: teacher, eventIDs: ids, at: Date())
            try await repository.finishAttempt(teacherID: teacher, eventIDs: ids, functionalError: false)
        }
        #expect(try await repository.discardNeverAttempted(sessionID: session.id, teacherID: teacher) == !attempted)
        #expect(try await repository.activeSession(teacherID: teacher)?.id == (attempted ? session.id : nil))
        #expect(try await repository.pendingEvents(teacherID: teacher, limit: 50).count == (attempted ? 2 : 0))
    }
}

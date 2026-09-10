import Foundation
import SwiftData
import Testing
@testable import teachLog

struct TrackingPersistenceTests {
    private let teacherID = UUID()
    private let contextID = UUID()
    private let activity = ActivityReference(id: UUID(), name: "Preparación")
    private let start = Date(timeIntervalSince1970: 1_789_000_000)

    private func databaseURL() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("teachlog-tracking-tests-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("test.store")
    }

    @Test func sessionAndOutboxSurviveReopening() async throws {
        let url = try databaseURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let initial: ActivitySession
        let events: [PendingEvent]
        do {
            let repository = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: url))
            initial = try await repository.start(teacherID: teacherID, contextID: contextID, activity: activity, at: start)
            events = try await repository.pendingEvents(teacherID: teacherID, limit: 100)
            #expect(events.map(\.sequenceNumber) == [1, 2])
            #expect(events.map { $0.payload.contractName } == ["SessionStarted", "ActivityStarted"])
        }
        let reopened = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: url))
        #expect(try await reopened.activeSession(teacherID: teacherID) == initial)
        #expect(try await reopened.pendingEvents(teacherID: teacherID, limit: 100) == events)
        let paused = try await reopened.apply(.sessionPaused, sessionID: initial.id, teacherID: teacherID, at: start.addingTimeInterval(60))
        #expect(paused.state == .paused)
        let after = try await reopened.pendingEvents(teacherID: teacherID, limit: 100)
        #expect(after.last?.sequenceNumber == 3)
        #expect(after.last?.deviceId == events.first?.deviceId)
        let payload = try TrackingEventMapper.payload(events[0])
        #expect(payload["teacher_id"] == nil)
        #expect(payload["teaching_context_id"] == .string(contextID.uuidString))
        #expect(try TrackingEventMapper.payload(events[1])["teaching_context_id"] == nil)
    }

    @Test(arguments: [true, false]) func pauseResumeAndCompletionUseTimestamps(sameActivity: Bool) async throws {
        let url = try databaseURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let repository = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: url))
        let session = try await repository.start(teacherID: teacherID, contextID: contextID, activity: activity, at: start)
        _ = try await repository.apply(.sessionPaused, sessionID: session.id, teacherID: teacherID, at: start.addingTimeInterval(60))
        let resumedID = UUID()
        _ = try await repository.apply(.sessionResumed(segmentId: resumedID, activityDefinitionId: sameActivity ? nil : activity.id), sessionID: session.id, teacherID: teacherID, at: start.addingTimeInterval(90))
        let completed = try await repository.apply(.sessionCompleted, sessionID: session.id, teacherID: teacherID, at: start.addingTimeInterval(150))
        #expect(completed.activeDuration(at: start.addingTimeInterval(900)) == 120)
        #expect(completed.segments.count == 2)
        #expect(completed.segments[1].id == resumedID)
        #expect(completed.segments[1].activity.id == activity.id)
        let events = try await repository.pendingEvents(teacherID: teacherID, limit: 100)
        let payload = try TrackingEventMapper.payload(events[3])
        #expect(payload["activity_definition_id"] == (sameActivity ? nil : .string(activity.id.uuidString)))
        #expect(completed.pauses[0].endedAt == start.addingTimeInterval(90))
        #expect(try await repository.activeSession(teacherID: teacherID) == nil)
        await #expect(throws: TrackingError.invalidTransition) {
            try await repository.apply(.sessionCancelled(reason: nil), sessionID: session.id, teacherID: teacherID, at: start.addingTimeInterval(160))
        }
        #expect(try await repository.pendingEvents(teacherID: teacherID, limit: 100).count == 5)
    }

    @Test func invalidMutationRollsBackSessionAndSequence() async throws {
        let url = try databaseURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let repository = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: url))
        let session = try await repository.start(teacherID: teacherID, contextID: contextID, activity: activity, at: start)
        let existingID = try #require(session.segments.first?.id)
        // Closing the current segment happens before detecting the duplicate ID.
        // Rollback must reopen it and must not leave an event or reserve sequence 3.
        await #expect(throws: TrackingError.invalidTransition) {
            try await repository.apply(.activityStarted(segmentId: existingID, activityDefinitionId: activity.id), sessionID: session.id, teacherID: teacherID, at: start.addingTimeInterval(20))
        }
        #expect(try await repository.session(id: session.id, teacherID: teacherID) == session)
        _ = try await repository.apply(.sessionPaused, sessionID: session.id, teacherID: teacherID, at: start.addingTimeInterval(30))
        #expect(try await repository.pendingEvents(teacherID: teacherID, limit: 100).map(\.sequenceNumber) == [1, 2, 3])
    }

    @Test func accountIsolationAndPartialAcknowledgement() async throws {
        let url = try databaseURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let repository = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: url))
        let first = try await repository.start(teacherID: teacherID, contextID: contextID, activity: activity, at: start)
        let otherTeacher = UUID()
        _ = try await repository.start(teacherID: otherTeacher, contextID: contextID, activity: activity, at: start)
        await #expect(throws: TrackingError.sessionNotFound) { try await repository.session(id: first.id, teacherID: otherTeacher) }
        let events = try await repository.pendingEvents(teacherID: teacherID, limit: 100)
        let ids = Set(events.map(\.id))
        try await repository.acknowledge(teacherID: teacherID, sentIDs: ids, accepted: [events[0].id], ignored: [], rejected: [])
        #expect(try await repository.pendingEvents(teacherID: teacherID, limit: 100).map(\.id) == [events[1].id])
        await #expect(throws: TrackingError.invalidAcknowledgement) {
            try await repository.acknowledge(teacherID: otherTeacher, sentIDs: ids, accepted: ids, ignored: [], rejected: [])
        }
        try await repository.acknowledge(teacherID: teacherID, sentIDs: [events[1].id], accepted: [], ignored: [], rejected: [events[1].id])
        #expect(try await repository.pendingEvents(teacherID: teacherID, limit: 100).isEmpty)
        #expect(try await repository.pendingEvents(teacherID: otherTeacher, limit: 100).map(\.sequenceNumber) == [3, 4])
    }

    @Test func concurrentStartAllowsOneSessionAndOneAtomicEventPair() async throws {
        let url = try databaseURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let repository = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: url))
        let successes = await withTaskGroup(of: Bool.self, returning: Int.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    (try? await repository.start(teacherID: teacherID, contextID: contextID, activity: activity, at: start)) != nil
                }
            }
            var total = 0
            for await success in group { if success { total += 1 } }
            return total
        }
        #expect(successes == 1)
        #expect(try await repository.pendingEvents(teacherID: teacherID, limit: 100).count == 2)
    }

    @Test func interruptedAttemptRetainsPayloadAndIdentityAfterReopen() async throws {
        let url = try databaseURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let events: [PendingEvent]
        do {
            let repository = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: url))
            _ = try await repository.start(teacherID: teacherID, contextID: contextID, activity: activity, at: start)
            events = try await repository.pendingEvents(teacherID: teacherID, limit: 100)
            try await repository.beginAttempt(teacherID: teacherID, eventIDs: Set(events.map(\.id)), at: Date())
            #expect(try await repository.pendingEvents(teacherID: teacherID, limit: 100).isEmpty)
        }
        let reopened = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: url))
        try await reopened.recoverInterruptedAttempts(teacherID: teacherID)
        let restored = try await reopened.pendingEvents(teacherID: teacherID, limit: 100)
        #expect(restored.map(\.id) == events.map(\.id))
        #expect(restored.map(\.payload) == events.map(\.payload))
        #expect(restored.map(\.sequenceNumber) == events.map(\.sequenceNumber))
        #expect(restored.allSatisfy { $0.attemptCount == 1 })
    }

    @MainActor @Test func sequenceFailureRollsBackBothInitialEventsAndSession() async throws {
        let url = try databaseURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let container = try TeachLogPersistence.makeContainer(url: url)
        let initialContext = ModelContext(container)
        let device = DeviceStateRecord()
        device.nextSequenceNumber = Int64.max - 1
        initialContext.insert(device)
        try initialContext.save()
        let repository = SwiftDataTrackingRepository(modelContainer: container)
        await #expect(throws: TrackingError.sequenceExhausted) {
            try await repository.start(teacherID: teacherID, contextID: contextID, activity: activity, at: start)
        }
        let verification = ModelContext(container)
        #expect(try verification.fetchCount(FetchDescriptor<SessionRecord>()) == 0)
        #expect(try verification.fetchCount(FetchDescriptor<PendingEventRecord>()) == 0)
        #expect(try verification.fetch(FetchDescriptor<DeviceStateRecord>()).first?.nextSequenceNumber == Int64.max - 1)
    }
}

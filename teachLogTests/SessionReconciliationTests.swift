import Foundation
import SwiftData
import Testing
@testable import teachLog

struct SessionReconciliationTests {
    private let teacher = UUID()
    private let start = Date(timeIntervalSince1970: 1_789_000_000)

    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("reconciliation-\(UUID())")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func completed(_ local: ActivitySession, version: Int64 = 10) -> ActivitySession {
        let end = start.addingTimeInterval(120)
        return .init(id: local.id, captureMode: local.captureMode, state: .completed,
            startedAt: start, endedAt: end,
            segments: local.segments.map {
                .init(id: $0.id, sessionId: local.id, activity: $0.activity, startedAt: $0.startedAt, endedAt: end)
            }, pauses: [], version: version, teachingContextId: local.teachingContextId, teachingContext: nil)
    }

    // Compare every persisted outbox field, including retry metadata, after reconciliation.
    @MainActor private func outbox(_ container: ModelContainer) throws -> [Data] {
        try ModelContext(container).fetch(FetchDescriptor<PendingEventRecord>(sortBy: [SortDescriptor(\.sequenceNumber)])).map {
            try JSONSerialization.data(withJSONObject: [
                $0.id.uuidString, $0.deviceSequence, $0.teacherId.uuidString, $0.sessionId.uuidString,
                $0.deviceId, String($0.sequenceNumber), String($0.occurredAt.timeIntervalSince1970),
                $0.eventType, $0.payloadData.base64EncodedString(), $0.batchId?.uuidString ?? "",
                $0.syncState, String($0.attemptCount), $0.lastAttemptAt.map { String($0.timeIntervalSince1970) } ?? "",
                $0.lastError ?? ""
            ])
        }
    }

    @MainActor @Test func acknowledgedSessionReconcilesAndSurvivesReopeningWithoutChangingOutbox() async throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("test.store")
        let container = try TeachLogPersistence.makeContainer(url: url)
        let repository = SwiftDataTrackingRepository(modelContainer: container)
        let local = try await repository.start(teacherID: teacher, contextID: UUID(), activity: .init(id: UUID(), name: "Preparación"), at: start)
        let events = try await repository.pendingEvents(teacherID: teacher, limit: 100)
        let ids = Set(events.map(\.id)), first = try #require(events.first?.id)
        try await repository.beginAttempt(teacherID: teacher, eventIDs: ids, at: start.addingTimeInterval(1))
        try await repository.acknowledge(teacherID: teacher, sentIDs: ids, accepted: [first], ignored: ids.subtracting([first]), rejected: [])
        let before = try outbox(container)
        let remote = completed(local)
        try await repository.importRemote(.init(session: remote, teacherID: teacher, recordedEventIDs: ids.union([UUID()])), teacherID: teacher)
        #expect(try await repository.session(id: local.id, teacherID: teacher) == remote)
        #expect(try await repository.activeSession(teacherID: teacher) == nil)
        #expect(try outbox(container) == before)
        let reopenedContainer = try TeachLogPersistence.makeContainer(url: url)
        let reopened = SwiftDataTrackingRepository(modelContainer: reopenedContainer)
        #expect(try await reopened.session(id: local.id, teacherID: teacher) == remote)
        #expect(try outbox(reopenedContainer) == before)
        try await reopened.importRemote(.init(session: completed(local, version: 9), teacherID: teacher, recordedEventIDs: ids), teacherID: teacher)
        #expect(try await reopened.session(id: local.id, teacherID: teacher) == remote)
    }

    @Test func missingConfirmedEventAndForeignOwnerPreserveSession() async throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: directory.appendingPathComponent("test.store")))
        let local = try await repository.start(teacherID: teacher, contextID: UUID(), activity: .init(id: UUID(), name: "Preparación"), at: start)
        let ids = Set(try await repository.pendingEvents(teacherID: teacher, limit: 100).map(\.id))
        try await repository.acknowledge(teacherID: teacher, sentIDs: ids, accepted: ids, ignored: [], rejected: [])
        await #expect(throws: TrackingError.remoteHistoryIncomplete) {
            try await repository.importRemote(.init(session: completed(local), teacherID: teacher, recordedEventIDs: ids.subtracting([try #require(ids.first)])), teacherID: teacher)
        }
        await #expect(throws: TrackingError.invalidStoredData) {
            try await repository.importRemote(.init(session: completed(local), teacherID: UUID(), recordedEventIDs: ids), teacherID: teacher)
        }
        #expect(try await repository.session(id: local.id, teacherID: teacher) == local)
        #expect(try await repository.syncState(sessionID: local.id, teacherID: teacher) == .synced)
    }

    @MainActor @Test(arguments: [SyncState.pending, .syncing, .error])
    func remoteEvidenceNeverAcknowledgesUnconfirmedEvents(_ state: SyncState) async throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let container = try TeachLogPersistence.makeContainer(url: directory.appendingPathComponent("test.store"))
        let repository = SwiftDataTrackingRepository(modelContainer: container)
        let local = try await repository.start(teacherID: teacher, contextID: UUID(), activity: .init(id: UUID(), name: "Preparación"), at: start)
        let events = try await repository.pendingEvents(teacherID: teacher, limit: 100)
        let ids = Set(events.map(\.id)), first = try #require(events.first?.id)
        // Keep one acknowledged event and one unconfirmed event in the same session.
        try await repository.acknowledge(teacherID: teacher, sentIDs: [first], accepted: [first], ignored: [], rejected: [])
        let remaining = ids.subtracting([first])
        #expect(!remaining.isEmpty)
        if state != .pending {
            try await repository.beginAttempt(teacherID: teacher, eventIDs: remaining, at: start.addingTimeInterval(1))
        }
        if state == .error {
            try await repository.acknowledge(teacherID: teacher, sentIDs: remaining, accepted: [], ignored: [], rejected: remaining)
        }
        let before = try outbox(container)
        try await repository.importRemote(.init(session: completed(local), teacherID: teacher, recordedEventIDs: ids), teacherID: teacher)
        #expect(try await repository.session(id: local.id, teacherID: teacher) == local)
        #expect(try await repository.syncState(sessionID: local.id, teacherID: teacher) == state)
        #expect(try outbox(container) == before)
    }
}

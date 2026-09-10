import Foundation
import SwiftData
import Testing
@testable import teachLog

@MainActor struct SessionEditDraftCompletionTests {
    private let teacher = UUID()
    private let start = Date(timeIntervalSince1970: 1000)
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("finish-edit-\(UUID())")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private func seed(_ repository: SwiftDataTrackingRepository) async throws -> (UUID, PreparedSessionEdit) {
        let id = UUID()
        let session = ActivitySession(id: id, captureMode: .live, state: .completed, startedAt: start, endedAt: start.addingTimeInterval(100),
            segments: [.init(id: UUID(), sessionId: id, activity: .init(id: UUID(), name: "Preparación"), startedAt: start, endedAt: start.addingTimeInterval(100))],
            pauses: [], version: 1, teachingContextId: UUID(), teachingContext: nil)
        try await repository.importRemote(session, teacherID: teacher)
        var draft = try SessionEditDraft(session: session)
        var distribution = try draft.distribution(periodID: draft.periods[0].id)
        try distribution.reduceLast(endingAt: start.addingTimeInterval(50))
        try distribution.append(activity: .init(id: UUID(), name: "Evaluación"))
        try draft.confirm(distribution)
        try await repository.saveDraft(draft, teacherID: teacher)
        return try await (id, repository.prepareDraft(sessionID: id, teacherID: teacher, at: start.addingTimeInterval(110)))
    }

    @Test func acknowledgedDraftCanCloseAndOldReceiptCannotDeleteNextDraft() async throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("test.store")
        let repository = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: url))
        let (id, receipt) = try await seed(repository)
        let ids = Set(receipt.eventIDs), first = try #require(receipt.eventIDs.first)
        try await repository.acknowledge(teacherID: teacher, sentIDs: ids, accepted: [first], ignored: ids.subtracting([first]), rejected: [])
        let container = try TeachLogPersistence.makeContainer(url: url)
        let reopened = SwiftDataTrackingRepository(modelContainer: container)
        let session = try await reopened.session(id: id, teacherID: teacher)
        try await reopened.finishPreparedDraft(sessionID: id, teacherID: UUID(), receipt: receipt)
        #expect(try await reopened.prepareDraft(sessionID: id, teacherID: teacher, at: Date()) == receipt)
        try await reopened.finishPreparedDraft(sessionID: id, teacherID: teacher, receipt: receipt)
        try await reopened.finishPreparedDraft(sessionID: id, teacherID: teacher, receipt: receipt)
        #expect(try await reopened.loadDraft(sessionID: id, teacherID: teacher) == nil)
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<DraftActivityPeriodRecord>()) == 0)
        #expect(try await reopened.session(id: id, teacherID: teacher) == session)
        let stored = try ModelContext(container).fetch(FetchDescriptor<PendingEventRecord>())
        #expect(Set(stored.map(\.id)) == ids)
        #expect(stored.allSatisfy { $0.syncState == "SYNCED" })
        var next = try SessionEditDraft(session: session)
        var distribution = try next.distribution(periodID: next.periods[0].id)
        distribution.assignLastActivity(.init(id: UUID(), name: "Otra actividad"))
        try next.confirm(distribution)
        try await reopened.saveDraft(next, teacherID: teacher)
        await #expect(throws: SessionEditDraftError.stalePreparation) {
            try await reopened.finishPreparedDraft(sessionID: id, teacherID: teacher, receipt: receipt)
        }
        #expect(try await reopened.loadDraft(sessionID: id, teacherID: teacher)?.periods == next.periods)
        let nextReceipt = try await reopened.prepareDraft(sessionID: id, teacherID: teacher, at: start.addingTimeInterval(120))
        #expect(nextReceipt.batchID != receipt.batchID)
        #expect(Set(nextReceipt.eventIDs).isDisjoint(with: ids))
        await #expect(throws: SessionEditDraftError.stalePreparation) {
            try await reopened.finishPreparedDraft(sessionID: id, teacherID: teacher, receipt: receipt)
        }
        #expect(try await reopened.prepareDraft(sessionID: id, teacherID: teacher, at: Date()) == nextReceipt)
    }

    @Test(arguments: [SyncState.pending, .syncing, .error])
    func unconfirmedEventsKeepPreparationProtected(_ state: SyncState) async throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let container = try TeachLogPersistence.makeContainer(url: directory.appendingPathComponent("test.store"))
        let repository = SwiftDataTrackingRepository(modelContainer: container)
        let (id, receipt) = try await seed(repository)
        let first = try #require(receipt.eventIDs.first), remaining = Set(receipt.eventIDs.dropFirst())
        try await repository.acknowledge(teacherID: teacher, sentIDs: [first], accepted: [first], ignored: [], rejected: [])
        if state != .pending { try await repository.beginAttempt(teacherID: teacher, eventIDs: remaining, at: Date()) }
        if state == .error {
            try await repository.acknowledge(teacherID: teacher, sentIDs: remaining, accepted: [], ignored: [], rejected: remaining)
        }
        await #expect(throws: SessionEditDraftError.preparationNotConfirmed) {
            try await repository.finishPreparedDraft(sessionID: id, teacherID: teacher, receipt: receipt)
        }
        #expect(try await repository.prepareDraft(sessionID: id, teacherID: teacher, at: Date()) == receipt)
        #expect(try await repository.syncState(sessionID: id, teacherID: teacher) == state)
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<PendingEventRecord>()) == receipt.eventIDs.count)
    }
}

import Foundation
import SwiftData
import Testing
@testable import teachLog

@MainActor struct SessionEditPreparationTests {
    private let teacher = UUID()
    private let start = Date(timeIntervalSince1970: 1000)
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("prepare-edit-\(UUID())")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private func seed(_ repository: SwiftDataTrackingRepository) async throws -> SessionEditDraft {
        let live = try await repository.start(teacherID: teacher, contextID: UUID(), activity: .init(id: UUID(), name: "Preparación"), at: start)
        let completed = try await repository.apply(.sessionCompleted, sessionID: live.id, teacherID: teacher, at: start.addingTimeInterval(600))
        var draft = try SessionEditDraft(session: completed)
        var distribution = try draft.distribution(periodID: draft.periods[0].id)
        try distribution.reduceLast(endingAt: start.addingTimeInterval(240))
        try distribution.append(activity: .init(id: UUID(), name: "Evaluación"))
        try draft.confirm(distribution)
        try await repository.saveDraft(draft, teacherID: teacher)
        return draft
    }

    @Test func rangePersistsAcrossRelaunchAndPreparesBoundsBeforeActivities() async throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("test.store")
        let repository = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: url))
        var draft = try await seed(repository)
        try draft.changeRange(startedAt: start.addingTimeInterval(-10), endedAt: start.addingTimeInterval(610))
        try await repository.saveDraft(draft, teacherID: teacher)
        let reopened = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: url))
        let restored = try #require(try await reopened.loadDraft(sessionID: draft.original.id, teacherID: teacher))
        #expect(restored.startedAt == draft.startedAt && restored.endedAt == draft.endedAt)
        #expect(restored.periods == draft.periods && restored.original == draft.original)
        let receipt = try await reopened.prepareDraft(expectedDraft: restored, teacherID: teacher, at: start.addingTimeInterval(620))
        let events = try await reopened.pendingEvents(teacherID: teacher, limit: 50).filter { receipt.eventIDs.contains($0.id) }
        #expect(events.first?.payload.contractName == "SessionEdited")
        let payload = try TrackingEventMapper.payload(try #require(events.first))
        #expect(payload["started_at"] != nil && payload["ended_at"] != nil)
        let saved = try await reopened.session(id: draft.original.id, teacherID: teacher)
        #expect(saved.startedAt == restored.startedAt && saved.endedAt == restored.endedAt)
        #expect(try await reopened.prepareDraft(sessionID: saved.id, teacherID: teacher, at: Date()) == receipt)
    }

    @Test func changedDraftCannotReplaceTheDraftThatWasValidated() async throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: directory.appendingPathComponent("test.store")))
        let validated = try await seed(repository)
        let before = try await repository.pendingEvents(teacherID: teacher, limit: 100)
        var changed = validated
        var distribution = try changed.distribution(periodID: changed.periods[1].id)
        distribution.assignLastActivity(.init(id: UUID(), name: "Actividad posterior"))
        try changed.confirm(distribution)
        try await repository.saveDraft(changed, teacherID: teacher)
        await #expect(throws: SessionEditDraftError.staleDraft) {
            try await repository.prepareDraft(expectedDraft: validated, teacherID: teacher, at: start.addingTimeInterval(610))
        }
        #expect(try await repository.session(id: validated.original.id, teacherID: teacher) == validated.original)
        #expect(try await repository.pendingEvents(teacherID: teacher, limit: 100) == before)
        #expect(try await repository.loadDraft(sessionID: validated.original.id, teacherID: teacher)?.periods == changed.periods)
        let receipt = try await repository.prepareDraft(expectedDraft: changed, teacherID: teacher, at: start.addingTimeInterval(620))
        #expect(!receipt.eventIDs.isEmpty)
        #expect(try await repository.session(id: validated.original.id, teacherID: teacher).segments == (try SessionEditPlan(draft: changed)).segments)
    }

    @Test func preparationIsAtomicAndIdempotentAfterReopeningAndAcknowledgement() async throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("test.store")
        let repository = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: url))
        let draft = try await seed(repository), id = draft.original.id
        let before = try await repository.pendingEvents(teacherID: teacher, limit: 100)
        let at = start.addingTimeInterval(610)
        let receipt = try await repository.prepareDraft(sessionID: id, teacherID: teacher, at: at)
        let events = try await repository.pendingEvents(teacherID: teacher, limit: 100)
        #expect(Array(events.prefix(before.count)) == before)
        let added = Array(events.dropFirst(before.count))
        #expect(added.map(\.id) == receipt.eventIDs)
        #expect(added.map(\.payload) == (try SessionEditPlan(draft: draft)).events)
        #expect(added.map(\.sequenceNumber) == [4, 5])
        #expect(added.allSatisfy { $0.occurredAt == at && $0.syncState == .pending })
        let updated = try await repository.session(id: id, teacherID: teacher)
        #expect(updated.segments == (try SessionEditPlan(draft: draft)).segments)
        #expect(updated.state == .completed)
        #expect(updated.startedAt == draft.original.startedAt && updated.endedAt == draft.original.endedAt)
        #expect(updated.pauses == draft.original.pauses)
        #expect(updated.teachingContextId == draft.original.teachingContextId)
        #expect(updated.version == draft.original.version)
        let reopened = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: url))
        #expect(try await reopened.prepareDraft(sessionID: id, teacherID: teacher, at: at.addingTimeInterval(50)) == receipt)
        #expect(try await reopened.pendingEvents(teacherID: teacher, limit: 100) == events)
        let ids = Set(events.map(\.id))
        try await reopened.acknowledge(teacherID: teacher, sentIDs: ids, accepted: ids, ignored: [], rejected: [])
        #expect(try await reopened.prepareDraft(sessionID: id, teacherID: teacher, at: at.addingTimeInterval(100)) == receipt)
        #expect(try await reopened.pendingEvents(teacherID: teacher, limit: 100).isEmpty)
    }

    @Test func sequenceFailureRollsBackSessionEventsDraftAndReservation() async throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("test.store")
        let container = try TeachLogPersistence.makeContainer(url: url)
        let repository = SwiftDataTrackingRepository(modelContainer: container)
        var draft = try await seed(repository)
        try draft.changeRange(startedAt: start.addingTimeInterval(-10), endedAt: start.addingTimeInterval(610))
        try await repository.saveDraft(draft, teacherID: teacher)
        let before = try await repository.pendingEvents(teacherID: teacher, limit: 100)
        let context = ModelContext(container)
        let device = try #require(context.fetch(FetchDescriptor<DeviceStateRecord>()).first)
        device.nextSequenceNumber = Int64.max - 1
        try context.save()
        let reopenedContainer = try TeachLogPersistence.makeContainer(url: url)
        let reopened = SwiftDataTrackingRepository(modelContainer: reopenedContainer)
        await #expect(throws: TrackingError.sequenceExhausted) {
            try await reopened.prepareDraft(sessionID: draft.original.id, teacherID: teacher, at: start.addingTimeInterval(610))
        }
        let restoredSession = try await reopened.session(id: draft.original.id, teacherID: teacher)
        #expect(restoredSession.segments == draft.original.segments)
        #expect(restoredSession == draft.original)
        #expect(try await reopened.pendingEvents(teacherID: teacher, limit: 100) == before)
        #expect(try await reopened.loadDraft(sessionID: draft.original.id, teacherID: teacher)?.periods == draft.periods)
        let check = ModelContext(reopenedContainer)
        #expect(try check.fetch(FetchDescriptor<DeviceStateRecord>()).first?.nextSequenceNumber == Int64.max - 1)
        let record = try #require(check.fetch(FetchDescriptor<SessionEditDraftRecord>()).first)
        #expect(record.status == "DRAFT" && record.batchId == nil && record.preparedEventIDsData == nil)
        let disk = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: url))
        #expect(try await disk.session(id: draft.original.id, teacherID: teacher) == draft.original)
        #expect(try await disk.pendingEvents(teacherID: teacher, limit: 100) == before)
    }

    @Test func foreignOwnerAndInvalidTimestampCannotPrepareDraft() async throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: directory.appendingPathComponent("test.store")))
        let draft = try await seed(repository)
        let before = try await repository.pendingEvents(teacherID: teacher, limit: 100)
        await #expect(throws: SessionEditDraftError.draftNotFound) {
            try await repository.prepareDraft(sessionID: draft.original.id, teacherID: UUID(), at: start.addingTimeInterval(610))
        }
        for at in [start, Date(timeIntervalSince1970: .infinity)] {
            await #expect(throws: TrackingError.invalidTimestamp) {
                try await repository.prepareDraft(sessionID: draft.original.id, teacherID: teacher, at: at)
            }
        }
        #expect(try await repository.pendingEvents(teacherID: teacher, limit: 100) == before)
        #expect(try await repository.session(id: draft.original.id, teacherID: teacher) == draft.original)
    }

    @Test func failedPreparationRestoresDeletedSegment() async throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("test.store")
        let container = try TeachLogPersistence.makeContainer(url: url)
        let context = ModelContext(container)
        let device = DeviceStateRecord()
        device.nextSequenceNumber = Int64.max - 1
        context.insert(device)
        try context.save()
        let repository = SwiftDataTrackingRepository(modelContainer: container)
        let id = UUID(), first = UUID(), second = UUID(), activity = ActivityReference(id: UUID(), name: "Preparación")
        let middle = start.addingTimeInterval(50), end = start.addingTimeInterval(100)
        let original = ActivitySession(id: id, captureMode: .live, state: .completed, startedAt: start, endedAt: end,
            segments: [.init(id: first, sessionId: id, activity: activity, startedAt: start, endedAt: middle),
                       .init(id: second, sessionId: id, activity: activity, startedAt: middle, endedAt: end)],
            pauses: [], version: 1, teachingContextId: UUID(), teachingContext: nil)
        try await repository.importRemote(original, teacherID: teacher)
        let draft = try SessionEditDraft(restoring: original,
            periods: [.init(id: first, activity: activity, startedAt: start, endedAt: end)])
        try await repository.saveDraft(draft, teacherID: teacher)
        await #expect(throws: TrackingError.sequenceExhausted) {
            try await repository.prepareDraft(sessionID: id, teacherID: teacher, at: end.addingTimeInterval(10))
        }
        #expect(try await repository.session(id: id, teacherID: teacher) == original)
        #expect(try await repository.loadDraft(sessionID: id, teacherID: teacher)?.periods == draft.periods)
        #expect(try await repository.pendingEvents(teacherID: teacher, limit: 100).isEmpty)
        let disk = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: url))
        #expect(try await disk.session(id: id, teacherID: teacher) == original)
    }
}

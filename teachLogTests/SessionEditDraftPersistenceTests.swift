import Foundation
import SwiftData
import Testing
@testable import teachLog

struct SessionEditDraftPersistenceTests {
    @MainActor @Test func preparedDraftCannotBeOverwrittenOrDiscardedAfterReopening() async throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("test.store"), teacher = UUID(), batch = UUID()
        let container = try TeachLogPersistence.makeContainer(url: url)
        let repository = SwiftDataTrackingRepository(modelContainer: container)
        let start = Date(timeIntervalSince1970: 1000)
        let live = try await repository.start(teacherID: teacher, contextID: UUID(), activity: .init(id: UUID(), name: "Preparación"), at: start)
        let session = try await repository.apply(.sessionCompleted, sessionID: live.id, teacherID: teacher, at: start.addingTimeInterval(100))
        let events = try await repository.pendingEvents(teacherID: teacher, limit: 100)
        let draft = try SessionEditDraft(session: session)
        try await repository.saveDraft(draft, teacherID: teacher)
        // Seed the future preparation boundary; this does not implement event preparation.
        let context = ModelContext(container)
        let record = try #require(context.fetch(FetchDescriptor<SessionEditDraftRecord>()).first)
        record.status = "PREPARED"; record.batchId = batch
        try context.save()
        let originalData = record.originalData, updatedAt = record.updatedAt
        let reopenedContainer = try TeachLogPersistence.makeContainer(url: url)
        let reopened = SwiftDataTrackingRepository(modelContainer: reopenedContainer)
        await #expect(throws: SessionEditDraftError.draftAlreadyPrepared) { try await reopened.saveDraft(draft, teacherID: teacher) }
        await #expect(throws: SessionEditDraftError.draftAlreadyPrepared) { try await reopened.discardDraft(sessionID: session.id, teacherID: teacher) }
        await #expect(throws: SessionEditDraftError.draftAlreadyPrepared) { try await reopened.loadDraft(sessionID: session.id, teacherID: teacher) }
        let preserved = try #require(ModelContext(reopenedContainer).fetch(FetchDescriptor<SessionEditDraftRecord>()).first)
        #expect(preserved.status == "PREPARED")
        #expect(preserved.batchId == batch)
        #expect(preserved.originalData == originalData)
        #expect(preserved.updatedAt == updatedAt)
        #expect(preserved.periods.map(\.id) == draft.periods.map(\.id))
        #expect(try await reopened.session(id: session.id, teacherID: teacher) == session)
        #expect(try await reopened.pendingEvents(teacherID: teacher, limit: 100) == events)
    }

    @Test func previousSchemaMigratesWithoutLosingTrackingData() async throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("test.store"), teacher = UUID()
        let session: ActivitySession
        let events: [PendingEvent]
        do {
            let schema = Schema([OnboardingSubmissionRecord.self, OnboardingStateRecord.self, SessionRecord.self,
                ActivitySegmentRecord.self, SessionPauseRecord.self, PendingEventRecord.self, DeviceStateRecord.self,
                TeachingContextRecord.self, ActivityDefinitionRecord.self, ActivityCatalogPageRecord.self])
            let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
            let repository = SwiftDataTrackingRepository(modelContainer: container)
            let start = Date(timeIntervalSince1970: 1000)
            let live = try await repository.start(teacherID: teacher, contextID: UUID(), activity: .init(id: UUID(), name: "Preparación"), at: start)
            session = try await repository.apply(.sessionCompleted, sessionID: live.id, teacherID: teacher, at: start.addingTimeInterval(100))
            events = try await repository.pendingEvents(teacherID: teacher, limit: 100)
        }
        let migrated = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: url))
        #expect(try await migrated.session(id: session.id, teacherID: teacher) == session)
        #expect(try await migrated.pendingEvents(teacherID: teacher, limit: 100) == events)
        let draft = try SessionEditDraft(session: session)
        try await migrated.saveDraft(draft, teacherID: teacher)
        #expect(try await migrated.loadDraft(sessionID: session.id, teacherID: teacher)?.periods == draft.periods)
    }

    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("draft-store-\(UUID())")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @MainActor @Test func editedDraftSurvivesReopeningAndDiscardLeavesSessionAndOutboxIntact() async throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("test.store")
        let teacher = UUID(), other = UUID(), start = Date(timeIntervalSince1970: 1000)
        let container = try TeachLogPersistence.makeContainer(url: url)
        let repository = SwiftDataTrackingRepository(modelContainer: container)
        let live = try await repository.start(teacherID: teacher, contextID: UUID(), activity: .init(id: UUID(), name: "Preparación"), at: start)
        let session = try await repository.apply(.sessionCompleted, sessionID: live.id, teacherID: teacher, at: start.addingTimeInterval(600))
        let events = try await repository.pendingEvents(teacherID: teacher, limit: 100)
        var draft = try SessionEditDraft(session: session)
        try await repository.saveDraft(draft, teacherID: teacher)
        var distribution = try draft.distribution(periodID: draft.periods[0].id)
        try distribution.reduceLast(endingAt: start.addingTimeInterval(240))
        try distribution.append(activity: .init(id: UUID(), name: "Evaluación"))
        try draft.confirm(distribution)
        try await repository.saveDraft(draft, teacherID: teacher)
        try await repository.saveDraft(draft, teacherID: teacher)
        let reopenedContainer = try TeachLogPersistence.makeContainer(url: url)
        let reopened = SwiftDataTrackingRepository(modelContainer: reopenedContainer)
        let restored = try #require(await reopened.loadDraft(sessionID: session.id, teacherID: teacher))
        #expect(restored.original == session)
        #expect(restored.periods == draft.periods)
        #expect(try await reopened.loadDraft(sessionID: session.id, teacherID: other) == nil)
        try await reopened.discardDraft(sessionID: session.id, teacherID: other)
        #expect(try await reopened.loadDraft(sessionID: session.id, teacherID: teacher) != nil)
        await #expect(throws: TrackingError.sessionNotFound) { try await reopened.saveDraft(draft, teacherID: other) }
        try await reopened.discardDraft(sessionID: session.id, teacherID: teacher)
        #expect(try await reopened.loadDraft(sessionID: session.id, teacherID: teacher) == nil)
        #expect(try ModelContext(reopenedContainer).fetchCount(FetchDescriptor<DraftActivityPeriodRecord>()) == 0)
        #expect(try await reopened.session(id: session.id, teacherID: teacher) == session)
        #expect(try await reopened.pendingEvents(teacherID: teacher, limit: 100) == events)
    }

    @Test func changedSessionRejectsSaveWithoutLosingExistingDraft() async throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: directory.appendingPathComponent("test.store")))
        let teacher = UUID(), id = UUID(), context = UUID()
        func session(version: Int64) -> ActivitySession {
            .init(id: id, captureMode: .live, state: .completed, startedAt: Date(timeIntervalSince1970: 1000),
                endedAt: Date(timeIntervalSince1970: 1100), segments: [], pauses: [], version: version,
                teachingContextId: context, teachingContext: nil)
        }
        try await repository.importRemote(session(version: 1), teacherID: teacher)
        let draft = try SessionEditDraft(session: session(version: 1))
        try await repository.saveDraft(draft, teacherID: teacher)
        try await repository.importRemote(session(version: 2), teacherID: teacher)
        await #expect(throws: SessionEditDraftError.staleSession) { try await repository.saveDraft(draft, teacherID: teacher) }
        let restored = try #require(await repository.loadDraft(sessionID: id, teacherID: teacher))
        #expect(restored.periods == draft.periods)
        #expect(restored.original.version == 1)
        #expect(try await repository.session(id: id, teacherID: teacher).version == 2)
    }
}

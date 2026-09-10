import Foundation
import SwiftData
import Testing
@testable import teachLog

struct RetrospectiveDraftTests {
    private func context() throws -> TeachingContext {
        .init(id: UUID(), period: .init(id: UUID(), code: "2026", label: "2026",
            startDate: try .init("2026-01-01"), endDate: try .init("2026-12-31")),
            course: .init(id: UUID(), code: "C", name: "Curso"), group: .init(id: UUID(), code: "G", name: "Grupo"))
    }
    @Test func sequentialDraftKeepsIdentityAndRestoresAfterEncoding() throws {
        let date = try CivilTimeResolver.resolve(day: .init("2026-09-01"), time: "10:00", timeZoneID: "America/Bogota")
        var draft = try RetrospectiveDraft(context: context(), timeZoneID: "America/Bogota", startedAt: date)
        let activity = ActivityReference(id: UUID(), name: "Actividad")
        try draft.append(activity: activity, duration: 60)
        let first = draft.periods[0]
        try draft.append(activity: activity, duration: 120)
        try draft.editLast(activity: activity, duration: 30)
        #expect(draft.periods[0] == first)
        #expect(draft.periods[1].startedAt == first.endedAt)
        try draft.validate(now: date.addingTimeInterval(600))
        let restored = try JSONDecoder().decode(RetrospectiveDraft.self, from: JSONEncoder().encode(draft))
        #expect(restored.periods == draft.periods && restored.timeZoneID == draft.timeZoneID)
        draft.removeLast()
        #expect(draft.endedAt == first.endedAt)
        #expect(throws: RetrospectiveError.invalidDuration) { try draft.append(activity: activity, duration: -.infinity) }
    }
    @Test func dstRequiresExplicitOccurrenceAndRejectsMissingHour() throws {
        #expect(throws: CivilTimeError.nonexistentTime) {
            try CivilTimeResolver.resolve(day: .init("2026-03-08"), time: "02:30", timeZoneID: "America/New_York")
        }
        #expect(throws: CivilTimeError.ambiguousTime) {
            try CivilTimeResolver.resolve(day: .init("2026-11-01"), time: "01:30", timeZoneID: "America/New_York")
        }
        let first = try CivilTimeResolver.resolve(day: .init("2026-11-01"), time: "01:30", timeZoneID: "America/New_York", laterOccurrence: false)
        let last = try CivilTimeResolver.resolve(day: .init("2026-11-01"), time: "01:30", timeZoneID: "America/New_York", laterOccurrence: true)
        #expect(last.timeIntervalSince(first) == 3600)
    }
    @Test func rejectsOutsidePeriodAndFutureTime() throws {
        let date = try CivilTimeResolver.resolve(day: .init("2025-12-31"), time: "23:00", timeZoneID: "America/Bogota")
        var draft = try RetrospectiveDraft(context: context(), timeZoneID: "America/Bogota", startedAt: date)
        try draft.append(activity: .init(id: UUID(), name: nil), duration: 60)
        #expect(throws: RetrospectiveError.outsideAcademicPeriod) { try draft.validate(now: date.addingTimeInterval(3600)) }
        #expect(throws: TrackingError.invalidTimestamp) { try draft.validate(now: date) }
    }
}

extension RetrospectiveDraftTests {
    @Test func persistentDraftPreparesAnIndivisibleIdempotentRetrospectiveSession() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("test.store"), teacher = UUID()
        let repository = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: url))
        let start = try CivilTimeResolver.resolve(day: .init("2026-09-01"), time: "10:00", timeZoneID: "America/Bogota")
        var draft = try RetrospectiveDraft(context: context(), timeZoneID: "America/Bogota", startedAt: start)
        try draft.append(activity: .init(id: UUID(), name: "Actividad"), duration: 60)
        try draft.append(activity: .init(id: UUID(), name: "Otra"), duration: 60)
        try await repository.saveRetrospective(draft, teacherID: teacher)
        let reopened = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: url))
        let restored = try #require(try await reopened.retrospectiveDraft(teacherID: teacher))
        #expect(restored.periods == draft.periods && restored.timeZoneID == draft.timeZoneID)
        #expect(try await reopened.retrospectiveDraft(teacherID: UUID()) == nil)
        let receipt = try await reopened.prepareRetrospective(restored, teacherID: teacher, at: start.addingTimeInterval(600))
        let batch = try await reopened.nextBatch(teacherID: teacher)
        #expect(batch.map(\.id) == receipt.eventIDs)
        #expect(batch.map { $0.payload.contractName } == ["SessionStarted", "ActivityStarted", "ActivityStarted", "SessionCompleted"])
        #expect(batch.map(\.sequenceNumber) == [1, 2, 3, 4])
        let session = try await reopened.session(id: draft.id, teacherID: teacher)
        #expect(session.captureMode == .retrospective && session.state == .completed)
        #expect(session.activeDuration(at: Date()) == 120)
        #expect(try await reopened.prepareRetrospective(restored, teacherID: teacher, at: Date()) == receipt)
        let ids = Set(receipt.eventIDs)
        try await reopened.acknowledge(teacherID: teacher, sentIDs: ids, accepted: [receipt.eventIDs[0]], ignored: [], rejected: [])
        #expect(try await reopened.nextBatch(teacherID: teacher).map(\.id) == receipt.eventIDs)
        await #expect(throws: RetrospectiveError.prepared) { try await reopened.discardRetrospective(id: draft.id, teacherID: teacher) }
    }
    @Test func localConflictPreventsPreparationAndPreservesDraft() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: directory.appendingPathComponent("test.store")))
        let teacher = UUID(), context = try context()
        let start = try CivilTimeResolver.resolve(day: .init("2026-09-01"), time: "10:00", timeZoneID: "America/Bogota")
        _ = try await repository.start(teacherID: teacher, contextID: context.id, activity: .init(id: UUID(), name: nil), at: start)
        var draft = try RetrospectiveDraft(context: context, timeZoneID: "America/Bogota", startedAt: start)
        try draft.append(activity: .init(id: UUID(), name: nil), duration: 60)
        try await repository.saveRetrospective(draft, teacherID: teacher)
        await #expect(throws: SessionConflictError.overlap) {
            try await repository.prepareRetrospective(draft, teacherID: teacher, at: start.addingTimeInterval(600))
        }
        #expect(try await repository.pendingEvents(teacherID: teacher, limit: 50).count == 2)
        #expect(try await repository.retrospectiveDraft(teacherID: teacher)?.id == draft.id)
    }
}

extension RetrospectiveDraftTests {
    @MainActor @Test func sequenceFailureLeavesNoPartialRetrospectiveSession() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("test.store"), teacher = UUID()
        let container = try TeachLogPersistence.makeContainer(url: url)
        let context = ModelContext(container), device = DeviceStateRecord()
        device.nextSequenceNumber = Int64.max - 1
        context.insert(device); try context.save()
        let repository = SwiftDataTrackingRepository(modelContainer: container)
        let start = try CivilTimeResolver.resolve(day: .init("2026-09-01"), time: "10:00", timeZoneID: "America/Bogota")
        var draft = try RetrospectiveDraft(context: self.context(), timeZoneID: "America/Bogota", startedAt: start)
        try draft.append(activity: .init(id: UUID(), name: nil), duration: 60)
        try await repository.saveRetrospective(draft, teacherID: teacher)
        await #expect(throws: TrackingError.sequenceExhausted) {
            try await repository.prepareRetrospective(draft, teacherID: teacher, at: start.addingTimeInterval(600))
        }
        #expect(try await repository.recentSessions(teacherID: teacher, limit: 50).isEmpty)
        #expect(try await repository.pendingEvents(teacherID: teacher, limit: 50).isEmpty)
        #expect(try await repository.retrospectiveDraft(teacherID: teacher)?.periods == draft.periods)
        let reopenedContainer = try TeachLogPersistence.makeContainer(url: url)
        let reopened = SwiftDataTrackingRepository(modelContainer: reopenedContainer)
        #expect(try await reopened.retrospectiveDraft(teacherID: teacher)?.periods == draft.periods)
        #expect(try ModelContext(reopenedContainer).fetch(FetchDescriptor<DeviceStateRecord>()).first?.nextSequenceNumber == Int64.max - 1)
    }
}

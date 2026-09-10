import Foundation
import Testing
@testable import teachLog

struct SessionEditActivityValidatorTests {
    private let teacher = UUID(), contextID = UUID(), activityID = UUID()
    private func draft() throws -> SessionEditDraft {
        let id = UUID(), start = Date(timeIntervalSince1970: 1000), end = Date(timeIntervalSince1970: 1100)
        let original = ActivitySession(id: id, captureMode: .live, state: .completed, startedAt: start, endedAt: end,
            segments: [], pauses: [], version: 1, teachingContextId: contextID, teachingContext: nil)
        var draft = try SessionEditDraft(session: original)
        var distribution = try draft.distribution(periodID: draft.periods[0].id)
        distribution.assignLastActivity(.init(id: activityID, name: "Preparación"))
        try draft.confirm(distribution)
        return draft
    }

    @Test(arguments: ["valid", "missing", "otherTeacher", "otherContext", "inactive"])
    func validatesCachedAvailabilityWithinOwnerAndContext(_ scenario: String) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("edit-catalog-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let container = try TeachLogPersistence.makeContainer(url: directory.appendingPathComponent("test.store"))
        let cache = SwiftDataCatalogCache(modelContainer: container)
        let owner = scenario == "otherTeacher" ? UUID() : teacher
        let context = scenario == "otherContext" ? UUID() : contextID
        if scenario != "missing" {
            let activity = ActivityDefinition(id: activityID, code: "PREP", name: "Preparación", description: nil,
                isActive: scenario != "inactive", teachingContextId: context, model: nil, category: nil)
            try await cache.savePage(.init(items: [activity], limit: 20, offset: 0), teacherID: owner,
                contextID: context, search: "", requestedLimit: 20, at: Date())
        }
        let validator = DefaultSessionEditActivityValidator(cache: cache)
        let draft = try draft()
        if scenario == "valid" { try await validator.validate(draft, teacherID: teacher) }
        else {
            await #expect(throws: SessionEditActivityError.unavailableActivity(activityID)) {
                try await validator.validate(draft, teacherID: teacher)
            }
        }
        let repository = SwiftDataTrackingRepository(modelContainer: container)
        #expect(try await repository.recentSessions(teacherID: teacher, limit: 20).isEmpty)
        #expect(try await repository.pendingEvents(teacherID: teacher, limit: 100).isEmpty)
    }

    @Test func deletingWithoutReassigningDoesNotRequireHistoricalCatalog() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("edit-delete-catalog-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = SwiftDataCatalogCache(modelContainer: try TeachLogPersistence.makeContainer(url: directory.appendingPathComponent("test.store")))
        let id = UUID(), start = Date(timeIntervalSince1970: 1000), end = Date(timeIntervalSince1970: 1100)
        let original = ActivitySession(id: id, captureMode: .live, state: .completed, startedAt: start, endedAt: end,
            segments: [.init(id: UUID(), sessionId: id, activity: .init(id: activityID, name: nil), startedAt: start, endedAt: end)],
            pauses: [], version: 1, teachingContextId: contextID, teachingContext: nil)
        let draft = try SessionEditDraft(restoring: original,
            periods: [.init(id: UUID(), activity: nil, startedAt: start, endedAt: end)])
        try await DefaultSessionEditActivityValidator(cache: cache).validate(draft, teacherID: teacher)
    }
}

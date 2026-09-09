import Foundation
import Testing
@testable import teachLog

@MainActor struct HistoryViewModelTests {
    @Test func cachedNamesRespectOwnerContextAndHistoricalSnapshot() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("history-names-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let container = try TeachLogPersistence.makeContainer(url: directory.appendingPathComponent("test.store"))
        let repository = SwiftDataTrackingRepository(modelContainer: container)
        let cache = SwiftDataCatalogCache(modelContainer: container)
        let teacher = UUID(), context = UUID(), activityID = UUID(), secondSegment = UUID()
        let start = Date(timeIntervalSince1970: 1_789_000_000)
        let session = try await repository.start(teacherID: teacher, contextID: context,
            activity: .init(id: activityID, name: "Nombre histórico"), at: start)
        _ = try await repository.apply(.activityStarted(segmentId: secondSegment, activityDefinitionId: activityID),
            sessionID: session.id, teacherID: teacher, at: start.addingTimeInterval(30))
        let completed = try await repository.apply(.sessionCompleted, sessionID: session.id,
            teacherID: teacher, at: start.addingTimeInterval(60))
        let events = try await repository.pendingEvents(teacherID: teacher, limit: 100)
        func seed(owner: UUID, contextID: UUID, name: String) async throws {
            let activity = ActivityDefinition(id: activityID, code: "PREP", name: name, description: nil,
                isActive: true, teachingContextId: contextID, model: nil, category: nil)
            try await cache.savePage(.init(items: [activity], limit: 20, offset: 0), teacherID: owner,
                contextID: contextID, search: "", requestedLimit: 20, at: start)
        }
        try await seed(owner: UUID(), contextID: context, name: "Otro docente")
        try await seed(owner: teacher, contextID: UUID(), name: "Otro contexto")
        let model = HistoryViewModel(repository: repository, teacherID: teacher, cache: cache)
        await model.load()
        #expect(model.activityNames[secondSegment] == nil)
        try await seed(owner: teacher, contextID: context, name: "Nombre actual")
        await model.load()
        #expect(model.activityNames[secondSegment] == "Nombre actual")
        #expect(model.activityNames[session.segments[0].id] == "Nombre histórico")
        #expect(try await repository.session(id: session.id, teacherID: teacher) == completed)
        #expect(try await repository.pendingEvents(teacherID: teacher, limit: 100) == events)
        model.deactivate()
        #expect(model.activityNames.isEmpty)
    }

    @Test func loadsMoreWithoutDuplicatesAndKeepsAccountsSeparate() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("history-tests-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: directory.appendingPathComponent("test.store")))
        let teacher = UUID(), otherTeacher = UUID(), context = UUID()
        let start = Date(timeIntervalSince1970: 1_789_000_000)
        var ids = Set<UUID>()
        for index in 0..<21 {
            let at = start.addingTimeInterval(Double(index * 120))
            let session = try await repository.start(teacherID: teacher, contextID: context,
                activity: .init(id: UUID(), name: "Preparación"), at: at)
            _ = try await repository.apply(.sessionCompleted, sessionID: session.id, teacherID: teacher, at: at.addingTimeInterval(60))
            ids.insert(session.id)
        }
        _ = try await repository.start(teacherID: otherTeacher, contextID: context,
            activity: .init(id: UUID(), name: "Otro docente"), at: start)
        let model = HistoryViewModel(repository: repository, teacherID: teacher)
        await model.load()
        #expect(model.sessions.count == 20)
        #expect(model.hasMore)
        #expect(model.sessions.first?.startedAt == start.addingTimeInterval(2400))
        await model.load(more: true)
        #expect(model.sessions.count == 21)
        #expect(Set(model.sessions.map(\.id)) == ids)
        #expect(!model.hasMore)
        #expect(model.syncStates.values.allSatisfy { $0 == .pending })
        await model.load()
        #expect(model.sessions.count == 21)
        model.deactivate()
        await model.load()
        #expect(model.sessions.isEmpty)
        #expect(model.syncStates.isEmpty)
    }
}

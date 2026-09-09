import Foundation
import Testing
@testable import teachLog

@MainActor struct HistoryViewModelTests {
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

import Foundation
import Testing
@testable import teachLog

struct RemoteSessionPersistenceTests {
    @Test func newerResponseWithoutContextPreservesStoredSnapshot() async throws {
        let url = try databaseURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let original = session()
        let context = try TeachingContext(id: #require(original.teachingContextId),
            period: .init(id: UUID(), code: "2026B", label: "Segundo semestre",
                startDate: AcademicDate("2026-07-01"), endDate: AcademicDate("2026-12-31")),
            course: .init(id: UUID(), code: "PG", name: "Programación"),
            group: .init(id: UUID(), code: "A", name: "Grupo A"))
        func snapshot(version: Int64, context: TeachingContext?) -> ActivitySession {
            .init(id: original.id, captureMode: original.captureMode, state: original.state,
                startedAt: original.startedAt, endedAt: nil, segments: original.segments,
                pauses: [], version: version, teachingContextId: original.teachingContextId,
                teachingContext: context)
        }
        do {
            let repository = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: url))
            try await repository.importRemote(snapshot(version: 2, context: context), teacherID: teacher)
            try await repository.importRemote(snapshot(version: 3, context: nil), teacherID: teacher)
        }
        let reopened = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: url))
        let restored = try await reopened.session(id: original.id, teacherID: teacher)
        #expect(restored.version == 3)
        #expect(restored.teachingContext == context)
        #expect(try await reopened.pendingEvents(teacherID: teacher, limit: 100).isEmpty)
    }

    @Test func olderOrMissingVersionCannotReplaceImportedSession() async throws {
        let url = try databaseURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let repository = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: url))
        let original = session()
        try await repository.importRemote(original, teacherID: teacher)
        func changed(version: Int64?) -> ActivitySession {
            .init(id: original.id, captureMode: original.captureMode, state: .started,
                  startedAt: original.startedAt, endedAt: nil, segments: [], pauses: [],
                  version: version, teachingContextId: original.teachingContextId, teachingContext: nil)
        }
        try await repository.importRemote(changed(version: 1), teacherID: teacher)
        #expect(try await repository.session(id: original.id, teacherID: teacher) == original)
        await #expect(throws: TrackingError.invalidStoredData) {
            try await repository.importRemote(changed(version: nil), teacherID: teacher)
        }
        #expect(try await repository.session(id: original.id, teacherID: teacher) == original)
        #expect(try await repository.pendingEvents(teacherID: teacher, limit: 100).isEmpty)
    }

    private let teacher = UUID()
    private let start = Date(timeIntervalSince1970: 1_789_000_000)

    private func session(id: UUID = UUID(), segmentID: UUID = UUID()) -> ActivitySession {
        .init(id: id, captureMode: .live, state: .started, startedAt: start, endedAt: nil,
              segments: [.init(id: segmentID, sessionId: id, activity: .init(id: UUID(), name: "Preparación"), startedAt: start, endedAt: nil)],
              pauses: [], version: 2, teachingContextId: UUID(), teachingContext: nil)
    }

    private func databaseURL() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("remote-tests-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("test.store")
    }

    @Test func importedSessionSurvivesReopeningWithoutCreatingEvents() async throws {
        let url = try databaseURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let remote = session()
        do {
            let repository = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: url))
            try await repository.importRemote(remote, teacherID: teacher)
        }
        let repository = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: url))
        #expect(try await repository.activeSession(teacherID: teacher) == remote)
        #expect(try await repository.pendingEvents(teacherID: teacher, limit: 100).isEmpty)
        let paused = try await repository.apply(.sessionPaused, sessionID: remote.id, teacherID: teacher, at: start.addingTimeInterval(60))
        #expect(paused.activeDuration(at: start.addingTimeInterval(120)) == 60)
        #expect(try await repository.pendingEvents(teacherID: teacher, limit: 100).count == 1)
        try await repository.importRemote(remote, teacherID: teacher)
        #expect(try await repository.activeSession(teacherID: teacher) == paused)
    }

    @Test func sessionCollisionCannotTransferOwnership() async throws {
        let url = try databaseURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let repository = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: url))
        let remote = session(), otherTeacher = UUID()
        try await repository.importRemote(remote, teacherID: teacher)
        await #expect(throws: TrackingError.invalidStoredData) {
            try await repository.importRemote(remote, teacherID: otherTeacher)
        }
        #expect(try await repository.activeSession(teacherID: teacher) == remote)
        #expect(try await repository.activeSession(teacherID: otherTeacher) == nil)
    }

    @Test func segmentCollisionRollsBackEntireImport() async throws {
        let url = try databaseURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let repository = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: url))
        let segmentID = UUID(), otherTeacher = UUID()
        let remote = session(segmentID: segmentID)
        try await repository.importRemote(remote, teacherID: teacher)
        await #expect(throws: TrackingError.invalidStoredData) {
            try await repository.importRemote(session(segmentID: segmentID), teacherID: otherTeacher)
        }
        #expect(try await repository.activeSession(teacherID: teacher) == remote)
        #expect(try await repository.activeSession(teacherID: otherTeacher) == nil)
    }
}

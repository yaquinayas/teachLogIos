import Foundation
import Testing
@testable import teachLog

struct RemoteSessionPersistenceTests {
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

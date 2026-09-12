import Foundation
import SwiftData
import Testing
@testable import teachLog

struct HealthPersistenceTests {
    private let teacherID = UUID()
    private let start = Date(timeIntervalSince1970: 1_789_206_400)

    private func databaseURL() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("teachlog-health-tests-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("test.store")
    }

    private func operation(id: UUID = UUID(), value: Decimal = 842) -> AppleHealthOperationDTO {
        .upsert(record: AppleHealthRecordDTO(
            appleHealthSampleID: id.uuidString,
            startAt: start,
            endAt: start.addingTimeInterval(60),
            dataOrigin: "com.huami.midong",
            value: value,
            unit: .steps
        ), dataType: .steps)
    }

    @Test func pageAndAnchorSurviveReopeningAndPromoteOnlyAfterAcknowledgement() async throws {
        let url = try databaseURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let anchor = Data([1, 2, 3])
        let queued: [PendingHealthOperation]
        do {
            let repository = SwiftDataHealthRepository(modelContainer: try TeachLogPersistence.makeContainer(url: url))
            try await repository.stage(teacherID: teacherID, dataType: .steps,
                                       operations: [operation(), operation()], nextAnchor: anchor)
            queued = try await repository.pendingOperations(teacherID: teacherID, dataType: .steps)
            #expect(queued.count == 2)
            #expect(try await repository.confirmedAnchor(teacherID: teacherID, dataType: .steps) == nil)
            try await repository.beginAttempt(teacherID: teacherID, ids: Set(queued.map(\.id)), at: Date())
        }
        let reopened = SwiftDataHealthRepository(modelContainer: try TeachLogPersistence.makeContainer(url: url))
        #expect(try await reopened.pendingOperations(teacherID: teacherID, dataType: .steps).isEmpty)
        try await reopened.recoverInterruptedAttempts(teacherID: teacherID)
        let restored = try await reopened.pendingOperations(teacherID: teacherID, dataType: .steps)
        #expect(restored.map(\.id) == queued.map(\.id))
        #expect(restored.allSatisfy { $0.attemptCount == 1 })
        try await reopened.beginAttempt(teacherID: teacherID, ids: Set(restored.map(\.id)), at: Date())
        try await reopened.acknowledge(teacherID: teacherID, ids: Set(restored.map(\.id)))
        #expect(try await reopened.confirmedAnchor(teacherID: teacherID, dataType: .steps) == anchor)
    }

    @Test func pendingPagePreventsAnchorOverwriteAndPartialAcknowledgement() async throws {
        let repository = SwiftDataHealthRepository(modelContainer: try TeachLogPersistence.makeContainer(url: try databaseURL()))
        try await repository.stage(teacherID: teacherID, dataType: .steps,
                                   operations: [operation(), operation()], nextAnchor: Data([1]))
        await #expect(throws: HealthPersistenceError.pendingAnchorExists) {
            try await repository.stage(teacherID: teacherID, dataType: .steps,
                                       operations: [operation()], nextAnchor: Data([2]))
        }
        let queued = try await repository.pendingOperations(teacherID: teacherID, dataType: .steps)
        let one = try #require(queued.first)
        try await repository.beginAttempt(teacherID: teacherID, ids: [one.id], at: Date())
        await #expect(throws: HealthPersistenceError.invalidAcknowledgement) {
            try await repository.acknowledge(teacherID: teacherID, ids: [one.id])
        }
        #expect(try await repository.confirmedAnchor(teacherID: teacherID, dataType: .steps) == nil)
    }

    @Test func accountsAndTypesAreIsolated() async throws {
        let repository = SwiftDataHealthRepository(modelContainer: try TeachLogPersistence.makeContainer(url: try databaseURL()))
        let otherTeacher = UUID()
        let steps = operation()
        let heart = AppleHealthOperationDTO.delete(sampleID: UUID().uuidString, dataType: .heartRate)
        try await repository.stage(teacherID: teacherID, dataType: .steps, operations: [steps], nextAnchor: Data([1]))
        try await repository.stage(teacherID: otherTeacher, dataType: .heartRate, operations: [heart], nextAnchor: Data([2]))
        #expect(try await repository.pendingOperations(teacherID: teacherID, dataType: .steps).count == 1)
        #expect(try await repository.pendingOperations(teacherID: teacherID, dataType: .heartRate).isEmpty)
        #expect(try await repository.pendingOperations(teacherID: otherTeacher, dataType: .heartRate).count == 1)
    }

    @Test func emptyPageAdvancesAnchorWithoutCreatingOutbox() async throws {
        let repository = SwiftDataHealthRepository(modelContainer: try TeachLogPersistence.makeContainer(url: try databaseURL()))
        let anchor = Data([9])
        try await repository.stage(teacherID: teacherID, dataType: .heartRate, operations: [], nextAnchor: anchor)
        #expect(try await repository.confirmedAnchor(teacherID: teacherID, dataType: .heartRate) == anchor)
        #expect(try await repository.pendingOperations(teacherID: teacherID, dataType: .heartRate).isEmpty)
    }
}

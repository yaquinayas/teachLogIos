import Foundation
import SwiftData

@Model
final class HealthOutboxRecord {
    @Attribute(.unique) var id: UUID
    @Attribute(.unique) var operationKey: String
    var teacherId: UUID
    var dataType: String
    var operation: String
    var sourceRecordId: String
    var payloadData: Data
    var generationId: UUID
    var syncState: String
    var attemptCount: Int
    var createdAt: Date
    var lastAttemptAt: Date?
    var lastError: String?

    init(teacherID: UUID, dataType: HealthDataType, operation: AppleHealthOperationDTO,
         sourceRecordID: String, generationID: UUID, payloadData: Data, createdAt: Date) {
        id = UUID()
        operationKey = "\(teacherID.uuidString):\(dataType.rawValue):\(sourceRecordID):\(operation.operation.rawValue)"
        teacherId = teacherID
        self.dataType = dataType.rawValue
        self.operation = operation.operation.rawValue
        sourceRecordId = sourceRecordID
        self.payloadData = payloadData
        generationId = generationID
        syncState = HealthSyncState.pending.rawValue
        attemptCount = 0
        self.createdAt = createdAt
    }
}

@Model
final class HealthSyncStateRecord {
    @Attribute(.unique) var key: String
    var teacherId: UUID
    var dataType: String
    var confirmedAnchorData: Data?
    var pendingAnchorData: Data?
    var pendingGenerationId: UUID?
    var initialSyncComplete: Bool
    var lastSuccessfulSyncAt: Date?
    var lastError: String?

    init(teacherID: UUID, dataType: HealthDataType) {
        key = Self.key(teacherID: teacherID, dataType: dataType)
        teacherId = teacherID
        self.dataType = dataType.rawValue
        initialSyncComplete = false
    }

    static func key(teacherID: UUID, dataType: HealthDataType) -> String {
        "\(teacherID.uuidString):\(dataType.rawValue)"
    }
}

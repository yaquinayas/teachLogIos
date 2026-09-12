import Foundation

public enum HealthDataType: String, Codable, Sendable, CaseIterable {
    case heartRate = "HEART_RATE"
    case steps = "STEPS"
}

public enum HealthOperationKind: String, Codable, Sendable {
    case upsert = "UPSERT"
    case delete = "DELETE"
}

public enum HealthOperationStatus: String, Codable, Sendable {
    case accepted = "ACCEPTED"
    case ignored = "IGNORED"
    case deleted = "DELETED"
}

public enum HealthUnit: String, Codable, Sendable {
    case heartRate = "count/min"
    case steps = "count"
}

public enum HealthSyncConstants {
    public static let initialHistoryDays = 30
    public static let maximumBatchOperations = 1_000
    public static let maximumBodyBytes = 10 * 1_024 * 1_024
    public static let maximumAdditionalMetadataBytes = 64 * 1_024
}

public enum HealthSyncState: String, Codable, Sendable {
    case pending = "PENDING"
    case syncing = "SYNCING"
    case error = "ERROR"
}

public struct PendingHealthOperation: Sendable, Identifiable {
    public let id: UUID
    public let dataType: HealthDataType
    public let operation: AppleHealthOperationDTO
    public let generationID: UUID
    public let attemptCount: Int
}

public enum HealthPersistenceError: Error, Equatable {
    case pendingAnchorExists
    case duplicateOperation
    case invalidStoredData
    case invalidAcknowledgement
}

public enum HealthSyncError: Error, Equatable {
    case batchTooLarge
    case bodyTooLarge
    case invalidAcknowledgement
}

public enum HealthConnectionState: String, Sendable {
    case notConfigured
    case ready
    case syncing
    case requiresReview
}

public struct HealthProfileSnapshot: Sendable {
    public let available: Bool
    public let state: HealthConnectionState
    public let lastSuccessfulSyncAt: Date?
}

protocol HealthProfileService: Sendable {
    func status() async throws -> HealthProfileSnapshot
    func connectAndSynchronize() async throws -> HealthProfileSnapshot
    func synchronize() async throws -> HealthProfileSnapshot
}

protocol HealthRepository: Sendable {
    func stage(teacherID: UUID, dataType: HealthDataType, operations: [AppleHealthOperationDTO], nextAnchor: Data) async throws
    func pendingOperations(teacherID: UUID, dataType: HealthDataType) async throws -> [PendingHealthOperation]
    func confirmedAnchor(teacherID: UUID, dataType: HealthDataType) async throws -> Data?
    func beginAttempt(teacherID: UUID, ids: Set<UUID>, at: Date) async throws
    func finishAttempt(teacherID: UUID, ids: Set<UUID>, functionalError: Bool) async throws
    func acknowledge(teacherID: UUID, ids: Set<UUID>) async throws
    func recoverInterruptedAttempts(teacherID: UUID) async throws
    func profileSnapshot(teacherID: UUID, available: Bool) async throws -> HealthProfileSnapshot
    func isConfigured(teacherID: UUID) async throws -> Bool
}

protocol HealthBackgroundActivating: Sendable {
    func startIfConfigured() async
    func activate() async
    func synchronizeIfConfigured() async throws
}

import Foundation

public enum HealthDataType: String, Codable, Sendable {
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

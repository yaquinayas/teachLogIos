import Foundation

public enum CaptureMode: String, Codable, Sendable { case live = "LIVE", retrospective = "RETROSPECTIVE" }
public enum SessionState: String, Codable, Sendable { case started = "STARTED", paused = "PAUSED", completed = "COMPLETED", cancelled = "CANCELLED" }
public enum SyncState: String, Codable, Sendable { case pending = "PENDING", syncing = "SYNCING", synced = "SYNCED", error = "ERROR" }
public enum ClassificationState: String, Codable, Sendable { case unclassified = "UNCLASSIFIED", partiallyClassified = "PARTIALLY_CLASSIFIED", classified = "CLASSIFIED" }

public struct ActivityTaxonomyReference: Codable, Hashable, Sendable {
    public let id: UUID
    public let code: String
    public let name: String
}

public struct ActivityReference: Codable, Hashable, Sendable {
    public let id: UUID
    public let name: String?
}

public struct ActivityDefinition: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public let code: String
    public let name: String
    public let description: String?
    public let isActive: Bool
    public let teachingContextId: UUID?
    public let model: ActivityTaxonomyReference?
    public let category: ActivityTaxonomyReference?
}

public struct AcademicPeriod: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public let code: String
    public let label: String
    public let startDate: AcademicDate
    public let endDate: AcademicDate
}

public struct Course: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public let code: String
    public let name: String
}

public struct AcademicGroup: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public let code: String
    public let name: String
}

public struct TeachingContext: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public let period: AcademicPeriod
    public let course: Course
    public let group: AcademicGroup
}

public struct ActivitySegment: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public let sessionId: UUID
    public let activity: ActivityReference
    public let startedAt: Date
    public let endedAt: Date?
}

public struct SessionPause: Codable, Hashable, Sendable {
    public let startedAt: Date
    public let endedAt: Date?
}

public struct ActivitySession: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public let captureMode: CaptureMode
    public let state: SessionState
    public let startedAt: Date
    public let endedAt: Date?
    public let segments: [ActivitySegment]
    public let pauses: [SessionPause]
    public let version: Int64?
    public let teachingContextId: UUID?
    public let teachingContext: TeachingContext?
}

public struct DraftActivityPeriod: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var activity: ActivityReference?
    public var startedAt: Date
    public var endedAt: Date
}

public enum DraftValidationError: String, Error, Codable, Sendable {
    case duplicatePeriodID
    case invalidSessionRange, invalidPeriodRange, periodOutsideSession
    case periodOverlap, periodOverlapsPause, invalidPauseRange
    case pauseOutsideSession, pauseOverlap, unclassifiedPeriod, unclassifiedTime
}

public enum ActivityEvent: Codable, Hashable, Sendable {
    case sessionStarted(captureMode: CaptureMode, teachingContextId: UUID)
    case activityStarted(segmentId: UUID, activityDefinitionId: UUID)
    case sessionPaused
    case sessionResumed(segmentId: UUID, activityDefinitionId: UUID?)
    case sessionCompleted
    case activityEdited(segmentId: UUID, activityDefinitionId: UUID, startedAt: Date, endedAt: Date)
    case activityDeleted(segmentId: UUID)
    case sessionEdited(startedAt: Date, endedAt: Date)
    case sessionCancelled(reason: String?)
}

public struct PendingEvent: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let sessionId: UUID
    public let deviceId: String
    public let sequenceNumber: Int64
    public let occurredAt: Date
    public let payload: ActivityEvent
    public let syncState: SyncState
    public let attemptCount: Int
    public let lastAttemptAt: Date?
    public let lastError: String?
}

import Foundation
import SwiftData

@Model
final class SessionRecord {
    @Attribute(.unique) var id: UUID
    var teacherId: UUID
    var captureMode: String
    var state: String
    var startedAt: Date
    var endedAt: Date?
    var version: Int64?
    var teachingContextId: UUID
    var teachingContextSnapshot: Data?
    @Relationship(deleteRule: .cascade, inverse: \ActivitySegmentRecord.session)
    var segments: [ActivitySegmentRecord] = []
    @Relationship(deleteRule: .cascade, inverse: \SessionPauseRecord.session)
    var pauses: [SessionPauseRecord] = []

    init(id: UUID, teacherID: UUID, contextID: UUID, startedAt: Date) {
        self.id = id
        teacherId = teacherID
        teachingContextId = contextID
        self.startedAt = startedAt
        state = SessionState.started.rawValue
        captureMode = CaptureMode.live.rawValue
    }
}

@Model
final class ActivitySegmentRecord {
    @Attribute(.unique) var id: UUID
    var sessionId: UUID
    var activityDefinitionId: UUID
    var activityName: String?
    var startedAt: Date
    var endedAt: Date?
    var session: SessionRecord?
    init(id: UUID, sessionID: UUID, activity: ActivityReference, startedAt: Date) {
        self.id = id
        sessionId = sessionID
        activityDefinitionId = activity.id
        activityName = activity.name
        self.startedAt = startedAt
    }
}

@Model
final class SessionPauseRecord {
    @Attribute(.unique) var key: String
    var sessionId: UUID
    var startedAt: Date
    var endedAt: Date?
    var session: SessionRecord?
    init(sessionID: UUID, startedAt: Date) {
        sessionId = sessionID
        self.startedAt = startedAt
        key = "\(sessionID):\(startedAt.timeIntervalSince1970.bitPattern)"
    }
}

@Model
final class PendingEventRecord {
    @Attribute(.unique) var id: UUID
    @Attribute(.unique) var deviceSequence: String
    var teacherId: UUID
    var sessionId: UUID
    var deviceId: String
    var sequenceNumber: Int64
    var occurredAt: Date
    var eventType: String
    var payloadData: Data
    var batchId: UUID?
    var syncState: String
    var attemptCount: Int
    var lastAttemptAt: Date?
    var lastError: String?
    init(teacherID: UUID, sessionID: UUID, deviceID: String, sequence: Int64, at: Date, event: ActivityEvent) throws {
        id = UUID()
        teacherId = teacherID
        sessionId = sessionID
        deviceId = deviceID
        sequenceNumber = sequence
        deviceSequence = "\(deviceID):\(sequence)"
        occurredAt = at
        eventType = event.contractName
        payloadData = try JSONEncoder().encode(event)
        syncState = SyncState.pending.rawValue
        attemptCount = 0
    }
}

@Model
final class DeviceStateRecord {
    @Attribute(.unique) var key: String
    var deviceId: String
    var nextSequenceNumber: Int64
    init() {
        key = "installation"
        deviceId = UUID().uuidString
        nextSequenceNumber = 1
    }
}

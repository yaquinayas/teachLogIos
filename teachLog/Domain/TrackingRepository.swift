import Foundation

public protocol TrackingRepository: Sendable {
    func start(teacherID: UUID, contextID: UUID, activity: ActivityReference, at: Date) async throws -> ActivitySession
    func apply(_ event: ActivityEvent, sessionID: UUID, teacherID: UUID, at: Date) async throws -> ActivitySession
    func activeSession(teacherID: UUID) async throws -> ActivitySession?
    func session(id: UUID, teacherID: UUID) async throws -> ActivitySession
    func recentSessions(teacherID: UUID, limit: Int) async throws -> [ActivitySession]
    func hasNonCancelledSession(teacherID: UUID, overlapping interval: DateInterval) async throws -> Bool
    func syncState(sessionID: UUID, teacherID: UUID) async throws -> SyncState
    func importRemote(_ session: ActivitySession, teacherID: UUID) async throws
    func importRemote(_ snapshot: RemoteSessionSnapshot, teacherID: UUID) async throws
    func discardNeverAttempted(sessionID: UUID, teacherID: UUID) async throws -> Bool
    func nextBatch(teacherID: UUID) async throws -> [PendingEvent]
    func pendingEvents(teacherID: UUID, limit: Int) async throws -> [PendingEvent]
    func beginAttempt(teacherID: UUID, eventIDs: Set<UUID>, at: Date) async throws
    func finishAttempt(teacherID: UUID, eventIDs: Set<UUID>, functionalError: Bool) async throws
    func recoverInterruptedAttempts(teacherID: UUID) async throws
    func acknowledge(teacherID: UUID, sentIDs: Set<UUID>, accepted: Set<UUID>, ignored: Set<UUID>, rejected: Set<UUID>) async throws
}

public enum TrackingError: Error, Equatable {
    case sessionNotFound
    case activeSessionExists
    case invalidTransition
    case invalidTimestamp
    case invalidStoredData
    case invalidAcknowledgement
    case sequenceExhausted
    case batchTooLarge
    case unsupportedEvent
    case remoteHistoryIncomplete
}

public extension ActivityEvent {
    var contractName: String {
        switch self {
        case .sessionStarted: "SessionStarted"
        case .activityStarted: "ActivityStarted"
        case .sessionPaused: "SessionPaused"
        case .sessionResumed: "SessionResumed"
        case .sessionCompleted: "SessionCompleted"
        case .activityEdited: "ActivityEdited"
        case .activityDeleted: "ActivityDeleted"
        case .sessionEdited: "SessionEdited"
        case .sessionCancelled: "SessionCancelled"
        }
    }
}

public extension ActivitySession {
    func unclassifiedDuration(at now: Date) -> TimeInterval {
        let end = endedAt ?? now
        let classified = segments.reduce(0.0) { result, segment in
            let start = max(segment.startedAt, startedAt), finish = min(segment.endedAt ?? end, end)
            let paused = pauses.reduce(0.0) { sum, pause in
                sum + max(0, min(pause.endedAt ?? end, finish).timeIntervalSince(max(pause.startedAt, start)))
            }
            return result + max(0, finish.timeIntervalSince(start) - paused)
        }
        return max(0, activeDuration(at: now) - classified)
    }
    func classification(at now: Date) -> ClassificationState {
        let active = activeDuration(at: now), missing = unclassifiedDuration(at: now)
        if segments.isEmpty || (active > 0 && missing >= active) { return .unclassified }
        return missing > 0.001 ? .partiallyClassified : .classified
    }
    func activeDuration(at now: Date) -> TimeInterval {
        let end = endedAt ?? now
        let total = max(0, end.timeIntervalSince(startedAt))
        let paused = pauses.reduce(0.0) { result, pause in
            result + max(0, min(pause.endedAt ?? end, end).timeIntervalSince(max(pause.startedAt, startedAt)))
        }
        return max(0, total - paused)
    }
}

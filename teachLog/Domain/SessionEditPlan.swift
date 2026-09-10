import Foundation

public enum SessionEditPlanError: Error, Equatable {
    case noChanges
    case unsafeEventOrder
}

/// Expands bounds before activity changes and shrinks after them to keep intermediate states valid.
public struct SessionEditPlan: Sendable {
    public let segments: [ActivitySegment]
    public let events: [ActivityEvent]

    public init(draft: SessionEditDraft) throws {
        let validated = try SessionEditDraft(restoring: draft.original, periods: draft.periods, startedAt: draft.startedAt, endedAt: draft.endedAt)
        let sessionID = validated.original.id
        let target = validated.periods.compactMap { period -> ActivitySegment? in
            guard let activity = period.activity else { return nil }
            return .init(id: period.id, sessionId: sessionID, activity: activity,
                startedAt: period.startedAt, endedAt: period.endedAt)
        }
        var current = Dictionary(uniqueKeysWithValues: validated.original.segments.map { ($0.id, $0) })
        let targetIDs = Set(target.map(\.id))
        var ordered: [ActivityEvent] = []
        guard let originalEnd = validated.original.endedAt else { throw SessionEditDraftError.sessionNotCompleted }
        let expandedStart = min(validated.original.startedAt, validated.startedAt)
        let expandedEnd = max(originalEnd, validated.endedAt)
        if expandedStart != validated.original.startedAt || expandedEnd != originalEnd {
            ordered.append(.sessionEdited(startedAt: expandedStart, endedAt: expandedEnd))
        }
        for old in validated.original.segments.sorted(by: { $0.startedAt < $1.startedAt }) where !targetIDs.contains(old.id) {
            ordered.append(.activityDeleted(segmentId: old.id))
            current.removeValue(forKey: old.id)
        }
        var remaining = target.filter { segment in
            guard let old = current[segment.id] else { return true }
            return old.activity.id != segment.activity.id || old.startedAt != segment.startedAt || old.endedAt != segment.endedAt
        }
        while !remaining.isEmpty {
            guard let index = remaining.firstIndex(where: { candidate in
                !current.values.contains { other in
                    other.id != candidate.id && max(other.startedAt, candidate.startedAt)
                        < min(other.endedAt ?? .distantFuture, candidate.endedAt ?? .distantFuture)
                }
            }) else { throw SessionEditPlanError.unsafeEventOrder }
            let segment = remaining.remove(at: index)
            guard let end = segment.endedAt else { throw DraftValidationError.invalidPeriodRange }
            ordered.append(.activityEdited(segmentId: segment.id, activityDefinitionId: segment.activity.id,
                startedAt: segment.startedAt, endedAt: end))
            current[segment.id] = segment
        }
        if expandedStart != validated.startedAt || expandedEnd != validated.endedAt {
            ordered.append(.sessionEdited(startedAt: validated.startedAt, endedAt: validated.endedAt))
        }
        guard !ordered.isEmpty else { throw SessionEditPlanError.noChanges }
        segments = target
        events = ordered
    }
}

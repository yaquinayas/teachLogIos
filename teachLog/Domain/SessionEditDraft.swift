import Foundation

public enum SessionEditDraftError: Error, Equatable {
    case sessionNotCompleted
    case periodNotFound
    case draftNotFound
    case staleDistribution
    case staleSession
    case staleDraft
    case draftAlreadyPrepared
    case stalePreparation
    case preparationNotConfirmed
}

/// Fixed-range historical editing. Unclassified periods exist only in this draft;
/// they are not persisted as activity segments with a missing activity.
public struct SessionEditDraft: Sendable {
    public let original: ActivitySession
    public private(set) var periods: [DraftActivityPeriod]

    public init(session: ActivitySession) throws {
        guard session.state == .completed, let end = session.endedAt else {
            throw SessionEditDraftError.sessionNotCompleted
        }
        let classified = try session.segments.map { segment -> DraftActivityPeriod in
            guard segment.sessionId == session.id, let finish = segment.endedAt else {
                throw DraftValidationError.invalidPeriodRange
            }
            return .init(id: segment.id, activity: segment.activity, startedAt: segment.startedAt, endedAt: finish)
        }
        try SessionEditValidator.validate(startedAt: session.startedAt, endedAt: end,
            periods: classified, pauses: session.pauses, requiresCompleteClassification: false)
        // The validator guarantees closed, nonoverlapping intervals before this sweep.
        let occupied = (classified.map { (start: $0.startedAt, end: $0.endedAt) }
            + session.pauses.compactMap { pause in pause.endedAt.map { (start: pause.startedAt, end: $0) } })
            .sorted { $0.start < $1.start }
        var result = classified
        var cursor = session.startedAt
        for interval in occupied {
            if cursor < interval.start {
                result.append(.init(id: UUID(), activity: nil, startedAt: cursor, endedAt: interval.start))
            }
            cursor = interval.end
        }
        if cursor < end { result.append(.init(id: UUID(), activity: nil, startedAt: cursor, endedAt: end)) }
        original = session
        periods = result.sorted { $0.startedAt < $1.startedAt }
    }

    public func distribution(periodID: UUID) throws -> PeriodDistributionDraft {
        guard let period = periods.first(where: { $0.id == periodID }) else { throw SessionEditDraftError.periodNotFound }
        return try PeriodDistributionDraft(period: period)
    }

    public init(restoring session: ActivitySession, periods: [DraftActivityPeriod]) throws {
        try self.init(session: session)
        guard let end = session.endedAt else { throw SessionEditDraftError.sessionNotCompleted }
        try SessionEditValidator.validate(startedAt: session.startedAt, endedAt: end,
            periods: periods, pauses: session.pauses, requiresCompleteClassification: false)
        let coverage = (periods.map { (start: $0.startedAt, end: $0.endedAt) }
            + session.pauses.compactMap { pause in pause.endedAt.map { (start: pause.startedAt, end: $0) } })
            .sorted { $0.start < $1.start }
        var cursor = session.startedAt
        for interval in coverage {
            guard interval.start == cursor else { throw DraftValidationError.unclassifiedTime }
            cursor = interval.end
        }
        guard cursor == end else { throw DraftValidationError.unclassifiedTime }
        self.periods = periods.sorted { $0.startedAt < $1.startedAt }
    }

    public mutating func confirm(_ distribution: PeriodDistributionDraft) throws {
        guard let index = periods.firstIndex(where: { $0.id == distribution.original.id }) else {
            throw SessionEditDraftError.periodNotFound
        }
        guard periods[index] == distribution.original else { throw SessionEditDraftError.staleDistribution }
        let replacement = try distribution.confirmedPeriods()
        var candidate = periods
        candidate.replaceSubrange(index...index, with: replacement)
        guard let end = original.endedAt else { throw SessionEditDraftError.sessionNotCompleted }
        try SessionEditValidator.validate(startedAt: original.startedAt, endedAt: end,
            periods: candidate, pauses: original.pauses, requiresCompleteClassification: false)
        periods = candidate
    }
}

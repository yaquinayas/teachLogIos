import Foundation

/// Validates a historical draft without changing its session or generating events.
/// Complete coverage is required only when confirming a focused distribution.
public enum SessionEditValidator {
    /// Checks new bounds without trimming activities/pauses or changing the session.
    /// This is structural validation only; conflicts with other sessions need a separate check.
    public static func validateRangeChange(session: ActivitySession, startedAt: Date, endedAt: Date) throws {
        guard session.state == .completed, let originalEnd = session.endedAt else {
            throw SessionEditDraftError.sessionNotCompleted
        }
        let periods = try session.segments.map { segment -> DraftActivityPeriod in
            guard segment.sessionId == session.id, let end = segment.endedAt else {
                throw DraftValidationError.invalidPeriodRange
            }
            return .init(id: segment.id, activity: segment.activity,
                         startedAt: segment.startedAt, endedAt: end)
        }
        // Reject corrupt source data rather than silently repairing it by expanding bounds.
        try validate(startedAt: session.startedAt, endedAt: originalEnd,
                     periods: periods, pauses: session.pauses, requiresCompleteClassification: false)
        try validate(startedAt: startedAt, endedAt: endedAt,
                     periods: periods, pauses: session.pauses, requiresCompleteClassification: false)
    }

    public static func validate(startedAt: Date, endedAt: Date,
                                periods: [DraftActivityPeriod], pauses: [SessionPause],
                                requiresCompleteClassification: Bool) throws {
        func validRange(_ start: Date, _ end: Date) -> Bool {
            start.timeIntervalSince1970.isFinite && end.timeIntervalSince1970.isFinite && start < end
        }
        guard validRange(startedAt, endedAt) else { throw DraftValidationError.invalidSessionRange }
        guard Set(periods.map(\.id)).count == periods.count else { throw DraftValidationError.duplicatePeriodID }
        var pauseRanges: [(start: Date, end: Date)] = []
        for pause in pauses {
            guard let end = pause.endedAt, validRange(pause.startedAt, end) else {
                throw DraftValidationError.invalidPauseRange
            }
            guard pause.startedAt >= startedAt, end <= endedAt else { throw DraftValidationError.pauseOutsideSession }
            pauseRanges.append((pause.startedAt, end))
        }
        pauseRanges.sort { $0.start < $1.start }
        for index in pauseRanges.indices.dropFirst() {
            guard pauseRanges[index].start >= pauseRanges[index - 1].end else { throw DraftValidationError.pauseOverlap }
        }
        for period in periods {
            guard validRange(period.startedAt, period.endedAt) else { throw DraftValidationError.invalidPeriodRange }
            guard period.startedAt >= startedAt, period.endedAt <= endedAt else { throw DraftValidationError.periodOutsideSession }
        }
        let ordered = periods.sorted { $0.startedAt < $1.startedAt }
        for index in ordered.indices.dropFirst() {
            guard ordered[index].startedAt >= ordered[index - 1].endedAt else { throw DraftValidationError.periodOverlap }
        }
        for period in ordered {
            for pause in pauseRanges {
                guard max(period.startedAt, pause.start) >= min(period.endedAt, pause.end) else {
                    throw DraftValidationError.periodOverlapsPause
                }
            }
        }
        guard requiresCompleteClassification else { return }
        guard ordered.allSatisfy({ $0.activity != nil }) else { throw DraftValidationError.unclassifiedPeriod }
        // Pauses cover excluded time; all remaining time must have an activity.
        // Compare boundaries directly so even a short gap cannot be silently accepted.
        let coverage = (ordered.map { (start: $0.startedAt, end: $0.endedAt) } + pauseRanges)
            .sorted { $0.start < $1.start }
        var cursor = startedAt
        for range in coverage {
            guard range.start == cursor else { throw DraftValidationError.unclassifiedTime }
            cursor = range.end
        }
        guard cursor == endedAt else { throw DraftValidationError.unclassifiedTime }
    }
}

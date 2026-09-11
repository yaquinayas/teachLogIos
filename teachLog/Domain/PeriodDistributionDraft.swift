import Foundation

public enum PeriodDistributionError: Error, Equatable {
    case noRemainingTime
    case cannotRemoveOnlyPeriod
    case minimumSplitDuration
}

/// A working copy of one uninterrupted period, independent of the saved session.
/// Earlier activities become editable again only after removing later activities.
public struct PeriodDistributionDraft: Sendable {
    public let original: DraftActivityPeriod
    public private(set) var periods: [DraftActivityPeriod]

    public init(period: DraftActivityPeriod) throws {
        try SessionEditValidator.validate(startedAt: period.startedAt, endedAt: period.endedAt,
            periods: [period], pauses: [], requiresCompleteClassification: false)
        original = period
        periods = [period]
    }

    public var remainingDuration: TimeInterval {
        original.endedAt.timeIntervalSince(periods[periods.count - 1].endedAt)
    }

    public var canSplitLast: Bool {
        periods[periods.count - 1].endedAt.timeIntervalSince(periods[periods.count - 1].startedAt) >= 120
    }

    public mutating func assignLastActivity(_ activity: ActivityReference) {
        periods[periods.count - 1].activity = activity
    }

    public mutating func reduceLast(endingAt end: Date) throws {
        let last = periods[periods.count - 1]
        guard end.timeIntervalSince1970.isFinite, end > last.startedAt, end <= original.endedAt else {
            throw DraftValidationError.invalidPeriodRange
        }
        guard end.timeIntervalSince(last.startedAt) >= 60,
              end == original.endedAt || original.endedAt.timeIntervalSince(end) >= 60 else {
            throw PeriodDistributionError.minimumSplitDuration
        }
        periods[periods.count - 1].endedAt = end
    }

    public mutating func append(activity: ActivityReference) throws {
        try append(activity: Optional(activity))
    }

    public mutating func appendUnclassified() throws {
        try append(activity: nil)
    }

    private mutating func append(activity: ActivityReference?) throws {
        let start = periods[periods.count - 1].endedAt
        guard start < original.endedAt else { throw PeriodDistributionError.noRemainingTime }
        guard original.endedAt.timeIntervalSince(start) >= 60 else {
            throw PeriodDistributionError.minimumSplitDuration
        }
        periods.append(.init(id: UUID(), activity: activity, startedAt: start, endedAt: original.endedAt))
    }

    public mutating func removeLast() throws {
        guard periods.count > 1 else { throw PeriodDistributionError.cannotRemoveOnlyPeriod }
        periods.removeLast()
        // Also restore any remainder left by reducing the removed activity.
        periods[periods.count - 1].endedAt = original.endedAt
    }

    public func confirmedPeriods() throws -> [DraftActivityPeriod] {
        try SessionEditValidator.validate(startedAt: original.startedAt, endedAt: original.endedAt,
            periods: periods, pauses: [], requiresCompleteClassification: true)
        return periods
    }
}

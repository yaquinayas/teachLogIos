import Foundation

enum RetrospectiveError: Error { case invalidDuration, missingPeriodDates, outsideAcademicPeriod, noActivities, prepared }

struct RetrospectiveDraft: Codable, Sendable {
    let id: UUID
    let context: TeachingContext
    let timeZoneID: String
    let startedAt: Date
    private(set) var periods: [DraftActivityPeriod] = []
    var endedAt: Date { periods.last?.endedAt ?? startedAt }

    init(id: UUID = UUID(), context: TeachingContext, timeZoneID: String, startedAt: Date) throws {
        guard TimeZone(identifier: timeZoneID) != nil, startedAt.timeIntervalSince1970.isFinite else { throw CivilTimeError.invalidTime }
        self.id = id; self.context = context; self.timeZoneID = timeZoneID; self.startedAt = startedAt
    }
    init(restoring id: UUID, context: TeachingContext, timeZoneID: String, startedAt: Date, periods: [DraftActivityPeriod]) throws {
        try self.init(id: id, context: context, timeZoneID: timeZoneID, startedAt: startedAt)
        self.periods = periods
        try validate(now: endedAt)
    }
    mutating func append(activity: ActivityReference, duration: TimeInterval) throws {
        guard duration.isFinite, duration > 0 else { throw RetrospectiveError.invalidDuration }
        let end = endedAt.addingTimeInterval(duration)
        guard end.timeIntervalSince1970.isFinite else { throw RetrospectiveError.invalidDuration }
        periods.append(.init(id: UUID(), activity: activity, startedAt: endedAt, endedAt: end))
    }
    mutating func editLast(activity: ActivityReference, duration: TimeInterval) throws {
        guard let last = periods.last else { throw RetrospectiveError.noActivities }
        guard duration.isFinite, duration > 0 else { throw RetrospectiveError.invalidDuration }
        let end = last.startedAt.addingTimeInterval(duration)
        guard end.timeIntervalSince1970.isFinite else { throw RetrospectiveError.invalidDuration }
        periods[periods.count - 1] = .init(id: last.id, activity: activity, startedAt: last.startedAt, endedAt: end)
    }
    mutating func removeLast() { if !periods.isEmpty { periods.removeLast() } }
    func validate(now: Date) throws {
        guard !periods.isEmpty else { throw RetrospectiveError.noActivities }
        guard endedAt <= now else { throw TrackingError.invalidTimestamp }
        guard let zone = TimeZone(identifier: timeZoneID) else { throw CivilTimeError.invalidTime }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        func civilDay(_ date: Date) throws -> AcademicDate {
            let c = calendar.dateComponents([.year, .month, .day], from: date)
            return try AcademicDate(String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!))
        }
        let first = try civilDay(startedAt)
        // The end is exclusive: midnight at the next day still closes the preceding day.
        let lastInstant = endedAt == calendar.startOfDay(for: endedAt)
            ? calendar.date(byAdding: .day, value: -1, to: endedAt)! : endedAt
        let last = try civilDay(lastInstant)
        guard first >= context.period.startDate, last <= context.period.endDate else { throw RetrospectiveError.outsideAcademicPeriod }
        try SessionEditValidator.validate(startedAt: startedAt, endedAt: endedAt, periods: periods, pauses: [], requiresCompleteClassification: true)
    }
}

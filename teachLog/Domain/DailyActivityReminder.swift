import Foundation

struct DailyActivityReminderTime: Codable, Equatable, Sendable {
    let hour: Int
    let minute: Int

    init(hour: Int, minute: Int) {
        precondition((0 ... 23).contains(hour) && (0 ... 59).contains(minute))
        self.hour = hour
        self.minute = minute
    }

    static let defaultValue = DailyActivityReminderTime(hour: 20, minute: 0)
}

struct DailyActivityReminderSettings: Codable, Equatable, Sendable {
    var isEnabled: Bool
    var time: DailyActivityReminderTime

    static let defaultValue = DailyActivityReminderSettings(isEnabled: false, time: .defaultValue)
}

enum DailyActivityReminderAuthorization: Sendable, Equatable {
    case notDetermined
    case allowed
    case denied
}

struct DailyActivityReminderSnapshot: Sendable, Equatable {
    let settings: DailyActivityReminderSettings
    let authorization: DailyActivityReminderAuthorization
}

@MainActor
protocol DailyActivityReminderService: AnyObject, Sendable {
    func status() async -> DailyActivityReminderSnapshot
    func setEnabled(_ enabled: Bool) async throws -> DailyActivityReminderSnapshot
    func updateTime(_ time: DailyActivityReminderTime) async throws -> DailyActivityReminderSnapshot
}

enum DailyActivityReminderError: Error, Equatable {
    case authorizationDenied
}

enum DailyActivityReminderPolicy {
    static func nextOccurrence(
        for time: DailyActivityReminderTime,
        after now: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) -> Date? {
        var components = calendar.dateComponents([.year, .month, .day], from: now)
        components.hour = time.hour
        components.minute = time.minute
        components.second = 0
        guard let today = calendar.date(from: components) else { return nil }
        if today > now { return today }
        return calendar.date(byAdding: .day, value: 1, to: today)
    }

    static func dayInterval(containing date: Date, calendar: Calendar = .autoupdatingCurrent) -> DateInterval? {
        calendar.dateInterval(of: .day, for: date)
    }
}

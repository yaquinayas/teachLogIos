import Foundation

@MainActor
final class DailyActivityReminderPreferencesStore {
    private let defaults: UserDefaults
    private let keyPrefix: String

    init(defaults: UserDefaults = .standard, keyPrefix: String = "daily-activity-reminder") {
        self.defaults = defaults
        self.keyPrefix = keyPrefix
    }

    func load(teacherID: UUID) -> DailyActivityReminderSettings {
        guard let data = defaults.data(forKey: key(for: teacherID)),
              let value = try? JSONDecoder().decode(DailyActivityReminderSettings.self, from: data) else {
            return .defaultValue
        }
        return value
    }

    func save(_ settings: DailyActivityReminderSettings, teacherID: UUID) throws {
        defaults.set(try JSONEncoder().encode(settings), forKey: key(for: teacherID))
    }

    private func key(for teacherID: UUID) -> String {
        "\(keyPrefix).\(teacherID.uuidString.lowercased())"
    }
}

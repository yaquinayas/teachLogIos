import Foundation
import Testing
@testable import teachLog

struct DailyActivityReminderTests {
    @Test func nextOccurrenceUsesTodayOrTomorrowInLocalCalendar() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Bogota"))
        let morning = try #require(calendar.date(from: DateComponents(year: 2026, month: 9, day: 20, hour: 8)))
        let night = try #require(calendar.date(from: DateComponents(year: 2026, month: 9, day: 20, hour: 21)))
        let time = DailyActivityReminderTime(hour: 20, minute: 0)

        #expect(DailyActivityReminderPolicy.nextOccurrence(for: time, after: morning, calendar: calendar) ==
            calendar.date(from: DateComponents(year: 2026, month: 9, day: 20, hour: 20)))
        #expect(DailyActivityReminderPolicy.nextOccurrence(for: time, after: night, calendar: calendar) ==
            calendar.date(from: DateComponents(year: 2026, month: 9, day: 21, hour: 20)))
    }

    @MainActor @Test func preferencesAreDisabledByDefaultAndIsolatedByTeacher() async throws {
        let suite = "daily-reminder-tests-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = DailyActivityReminderPreferencesStore(defaults: defaults, keyPrefix: "test-reminder")
        let first = UUID()
        let second = UUID()

        #expect(store.load(teacherID: first) == .defaultValue)
        try store.save(.init(isEnabled: true, time: .init(hour: 7, minute: 30)), teacherID: first)
        #expect(store.load(teacherID: first) == .init(isEnabled: true, time: .init(hour: 7, minute: 30)))
        #expect(store.load(teacherID: second) == .defaultValue)
    }

    @Test func overlapIncludesActiveAndPendingSessionsButExcludesCancelled() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("teachlog-reminder-tests-\(UUID())")
            .appendingPathComponent("test.store")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let repository = SwiftDataTrackingRepository(modelContainer: try TeachLogPersistence.makeContainer(url: url))
        let teacherID = UUID()
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        let day = DateInterval(start: start.addingTimeInterval(-60), duration: 24 * 60 * 60)
        let session = try await repository.start(
            teacherID: teacherID,
            contextID: UUID(),
            activity: .init(id: UUID(), name: "Preparación"),
            at: start
        )

        #expect(try await repository.hasNonCancelledSession(teacherID: teacherID, overlapping: day))
        _ = try await repository.apply(
            .sessionCancelled(reason: nil),
            sessionID: session.id,
            teacherID: teacherID,
            at: start.addingTimeInterval(60)
        )
        #expect(try await !repository.hasNonCancelledSession(teacherID: teacherID, overlapping: day))
    }
}

import BackgroundTasks
import Foundation
import UIKit
import UserNotifications

extension Notification.Name {
    static let openRetrospectiveFromDailyReminder = Notification.Name("openRetrospectiveFromDailyReminder")
}

final class TeachLogNotificationDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    static let destinationKey = "teachlog-destination"
    static let retrospectiveDestination = "retrospective"
    static let pendingDestinationKey = "pending-daily-reminder-retrospective"

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        guard Self.isRetrospectiveReminder(notification.request.content.userInfo) else { return [] }
        return [.banner, .list, .sound]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        guard Self.isRetrospectiveReminder(response.notification.request.content.userInfo) else { return }
        UserDefaults.standard.set(true, forKey: Self.pendingDestinationKey)
        NotificationCenter.default.post(name: .openRetrospectiveFromDailyReminder, object: nil)
    }

    private static func isRetrospectiveReminder(_ userInfo: [AnyHashable: Any]) -> Bool {
        userInfo[destinationKey] as? String == retrospectiveDestination
    }
}

@MainActor
final class DailyActivityReminderController {
    static let taskIdentifier = "co.edu.unicauca.teachlog.daily-activity-reminder"
    static let notificationIdentifier = "daily-activity-reminder"

    private let tracking: any TrackingRepository
    private let preferences: DailyActivityReminderPreferencesStore
    private let notifications: UNUserNotificationCenter
    private let defaults: UserDefaults
    private let activeTeacherKey = "daily-activity-reminder.active-teacher"

    init(
        tracking: any TrackingRepository,
        preferences: DailyActivityReminderPreferencesStore = .init(),
        notifications: UNUserNotificationCenter = .current(),
        defaults: UserDefaults = .standard
    ) {
        self.tracking = tracking
        self.preferences = preferences
        self.notifications = notifications
        self.defaults = defaults
    }

    func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.taskIdentifier, using: nil) { [weak self] task in
            guard let refresh = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor [weak self] in self?.handle(refresh) }
        }
    }

    func service(teacherID: UUID) -> any DailyActivityReminderService {
        DefaultDailyActivityReminderService(teacherID: teacherID, controller: self)
    }

    func activate(teacherID: UUID) async {
        defaults.set(teacherID.uuidString, forKey: activeTeacherKey)
        await reschedule(teacherID: teacherID)
    }

    func deactivate() {
        defaults.removeObject(forKey: activeTeacherKey)
        cancelScheduledWork()
    }

    func status(teacherID: UUID) async -> DailyActivityReminderSnapshot {
        let settings = preferences.load(teacherID: teacherID)
        return DailyActivityReminderSnapshot(settings: settings, authorization: await authorization())
    }

    func setEnabled(_ enabled: Bool, teacherID: UUID) async throws -> DailyActivityReminderSnapshot {
        var settings = preferences.load(teacherID: teacherID)
        if enabled {
            let current = await authorization()
            if current == .notDetermined {
                let granted = try await notifications.requestAuthorization(options: [.alert, .sound])
                guard granted else { throw DailyActivityReminderError.authorizationDenied }
            } else if current == .denied {
                throw DailyActivityReminderError.authorizationDenied
            }
        }
        settings.isEnabled = enabled
        try preferences.save(settings, teacherID: teacherID)
        if enabled { await reschedule(teacherID: teacherID) }
        else { cancelScheduledWork() }
        return await status(teacherID: teacherID)
    }

    func updateTime(_ time: DailyActivityReminderTime, teacherID: UUID) async throws -> DailyActivityReminderSnapshot {
        var settings = preferences.load(teacherID: teacherID)
        settings.time = time
        try preferences.save(settings, teacherID: teacherID)
        if settings.isEnabled { await reschedule(teacherID: teacherID) }
        return await status(teacherID: teacherID)
    }

    func rescheduleForActiveUser() async {
        guard let teacherID = activeTeacherID else { return }
        await reschedule(teacherID: teacherID)
    }

    private var activeTeacherID: UUID? {
        defaults.string(forKey: activeTeacherKey).flatMap(UUID.init(uuidString:))
    }

    private func reschedule(teacherID: UUID) async {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskIdentifier)
        let settings = preferences.load(teacherID: teacherID)
        guard settings.isEnabled,
              let date = DailyActivityReminderPolicy.nextOccurrence(for: settings.time, after: Date()) else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.taskIdentifier)
        request.earliestBeginDate = date
        try? BGTaskScheduler.shared.submit(request)
    }

    private func handle(_ task: BGAppRefreshTask) {
        let work = Task { [weak self] in
            guard let self else { return false }
            return await self.performCheck()
        }
        task.expirationHandler = { work.cancel() }
        Task { @MainActor [weak self] in
            let success = await work.value
            task.setTaskCompleted(success: success)
            await self?.rescheduleForActiveUser()
        }
    }

    private func performCheck(now: Date = Date()) async -> Bool {
        guard !Task.isCancelled, let teacherID = activeTeacherID else { return false }
        let settings = preferences.load(teacherID: teacherID)
        guard settings.isEnabled,
              let interval = DailyActivityReminderPolicy.dayInterval(containing: now) else { return true }
        do {
            let hasSession = try await tracking.hasNonCancelledSession(teacherID: teacherID, overlapping: interval)
            guard !hasSession, !Task.isCancelled else { return true }
            let content = UNMutableNotificationContent()
            content.title = "Registra tus actividades"
            content.body = "Aún no tienes actividades registradas hoy. Puedes agregarlas ahora."
            content.sound = .default
            content.userInfo = [TeachLogNotificationDelegate.destinationKey: TeachLogNotificationDelegate.retrospectiveDestination]
            try await notifications.add(UNNotificationRequest(identifier: Self.notificationIdentifier, content: content, trigger: nil))
            return true
        } catch {
            return false
        }
    }

    private func cancelScheduledWork() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskIdentifier)
        notifications.removePendingNotificationRequests(withIdentifiers: [Self.notificationIdentifier])
        notifications.removeDeliveredNotifications(withIdentifiers: [Self.notificationIdentifier])
    }

    private func authorization() async -> DailyActivityReminderAuthorization {
        switch await notifications.notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: .allowed
        case .denied: .denied
        case .notDetermined: .notDetermined
        @unknown default: .denied
        }
    }
}

@MainActor
private final class DefaultDailyActivityReminderService: DailyActivityReminderService {
    private let teacherID: UUID
    private unowned let controller: DailyActivityReminderController

    init(teacherID: UUID, controller: DailyActivityReminderController) {
        self.teacherID = teacherID
        self.controller = controller
    }

    func status() async -> DailyActivityReminderSnapshot {
        await controller.status(teacherID: teacherID)
    }

    func setEnabled(_ enabled: Bool) async throws -> DailyActivityReminderSnapshot {
        try await controller.setEnabled(enabled, teacherID: teacherID)
    }

    func updateTime(_ time: DailyActivityReminderTime) async throws -> DailyActivityReminderSnapshot {
        try await controller.updateTime(time, teacherID: teacherID)
    }
}

import Foundation
import Observation

@MainActor @Observable final class ProfileViewModel {
    private(set) var snapshot: ProfileSnapshot?
    private(set) var loading = false
    private(set) var errorMessage: String?
    private(set) var health: HealthProfileSnapshot?
    private(set) var healthBusy = false
    private(set) var reminder: DailyActivityReminderSnapshot?
    private(set) var reminderBusy = false
    private let service: any ProfileService
    private let healthService: (any HealthProfileService)?
    private let reminderService: (any DailyActivityReminderService)?
    private var enabled = true

    init(service: any ProfileService, healthService: (any HealthProfileService)? = nil,
         reminderService: (any DailyActivityReminderService)? = nil) {
        self.service = service
        self.healthService = healthService
        self.reminderService = reminderService
    }
    func deactivate() { enabled = false; snapshot = nil; health = nil; reminder = nil }
    func load() async {
        guard enabled, !loading else { return }; loading = true; errorMessage = nil; defer { loading = false }
        do {
            async let profile = service.load()
            async let healthStatus = healthService?.status()
            async let reminderStatus = reminderService?.status()
            let (value, status, dailyReminder) = try await (profile, healthStatus, reminderStatus)
            if enabled { snapshot = value; health = status; reminder = dailyReminder }
        }
        catch { if enabled { errorMessage = "No fue posible cargar el perfil. Verifica la conexión e intenta de nuevo." } }
    }

    func connectHealth() async { await performHealthAction { try await $0.connectAndSynchronize() } }
    func synchronizeHealth() async { await performHealthAction { try await $0.synchronize() } }

    func setReminderEnabled(_ enabled: Bool) async {
        guard self.enabled, !reminderBusy, let reminderService else { return }
        reminderBusy = true
        errorMessage = nil
        defer { reminderBusy = false }
        do { reminder = try await reminderService.setEnabled(enabled) }
        catch DailyActivityReminderError.authorizationDenied {
            reminder = await reminderService.status()
            errorMessage = "Las notificaciones están desactivadas para TeachLog. Puedes habilitarlas en Configuración."
        } catch {
            errorMessage = "No fue posible guardar la configuración del recordatorio."
        }
    }

    func updateReminderTime(_ date: Date, calendar: Calendar = .autoupdatingCurrent) async {
        guard enabled, !reminderBusy, let reminderService else { return }
        let components = calendar.dateComponents([.hour, .minute], from: date)
        guard let hour = components.hour, let minute = components.minute else { return }
        reminderBusy = true
        errorMessage = nil
        defer { reminderBusy = false }
        do { reminder = try await reminderService.updateTime(.init(hour: hour, minute: minute)) }
        catch { errorMessage = "No fue posible guardar la hora del recordatorio." }
    }

    private func performHealthAction(
        _ action: (any HealthProfileService) async throws -> HealthProfileSnapshot
    ) async {
        guard enabled, !healthBusy, let healthService else { return }
        healthBusy = true
        errorMessage = nil
        defer { healthBusy = false }
        do { health = try await action(healthService) }
        catch { if enabled { errorMessage = "No fue posible sincronizar los datos de salud." } }
    }
}

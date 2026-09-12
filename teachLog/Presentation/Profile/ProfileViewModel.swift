import Observation

@MainActor @Observable final class ProfileViewModel {
    private(set) var snapshot: ProfileSnapshot?
    private(set) var loading = false
    private(set) var errorMessage: String?
    private(set) var health: HealthProfileSnapshot?
    private(set) var healthBusy = false
    private let service: any ProfileService
    private let healthService: (any HealthProfileService)?
    private var enabled = true

    init(service: any ProfileService, healthService: (any HealthProfileService)? = nil) {
        self.service = service
        self.healthService = healthService
    }
    func deactivate() { enabled = false; snapshot = nil; health = nil }
    func load() async {
        guard enabled, !loading else { return }; loading = true; errorMessage = nil; defer { loading = false }
        do {
            async let profile = service.load()
            async let healthStatus = healthService?.status()
            let (value, status) = try await (profile, healthStatus)
            if enabled { snapshot = value; health = status }
        }
        catch { if enabled { errorMessage = "No fue posible cargar el perfil. Verifica la conexión e intenta de nuevo." } }
    }

    func connectHealth() async { await performHealthAction { try await $0.connectAndSynchronize() } }
    func synchronizeHealth() async { await performHealthAction { try await $0.synchronize() } }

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

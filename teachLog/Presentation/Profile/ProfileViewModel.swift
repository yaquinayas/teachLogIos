import Observation

@MainActor @Observable final class ProfileViewModel {
    private(set) var snapshot: ProfileSnapshot?
    private(set) var loading = false
    private(set) var errorMessage: String?
    private let service: any ProfileService
    private var enabled = true

    init(service: any ProfileService) { self.service = service }
    func deactivate() { enabled = false; snapshot = nil }
    func load() async {
        guard enabled, !loading else { return }; loading = true; errorMessage = nil; defer { loading = false }
        do { let value = try await service.load(); if enabled { snapshot = value } }
        catch { if enabled { errorMessage = "No fue posible cargar el perfil. Verifica la conexión e intenta de nuevo." } }
    }
}

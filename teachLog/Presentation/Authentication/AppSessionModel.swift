import Foundation
import Observation

@MainActor @Observable
final class AppSessionModel {
    enum Route { case checking, login, onboarding, main }
    private(set) var route: Route = .checking
    private(set) var isBusy = false
    private(set) var form: OnboardingForm?
    private(set) var responseSubmitted = false
    private(set) var home: HomeViewModel?
    private(set) var history: HistoryViewModel?
    private(set) var profile: ProfileViewModel?
    var errorMessage: String?
    private let authentication: any AuthenticationRepository
    private let onboarding: any OnboardingRepository
    private let onSessionEnded: (@MainActor () -> Void)?
    private var submissionID = UUID()
    private let makeHome: (@MainActor () async throws -> HomeViewModel)?
    private let makeHistory: (@MainActor () async throws -> HistoryViewModel)?
    private let makeProfile: (@MainActor () async throws -> ProfileViewModel)?

    init(authentication: any AuthenticationRepository, onboarding: any OnboardingRepository,
         onSessionEnded: (@MainActor () -> Void)? = nil,
         makeHome: (@MainActor () async throws -> HomeViewModel)? = nil,
         makeHistory: (@MainActor () async throws -> HistoryViewModel)? = nil,
         makeProfile: (@MainActor () async throws -> ProfileViewModel)? = nil) {
        self.authentication = authentication
        self.onboarding = onboarding
        self.onSessionEnded = onSessionEnded
        self.makeHome = makeHome
        self.makeHistory = makeHistory
        self.makeProfile = makeProfile
    }

    func restore() async {
        guard !isBusy else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            guard try await authentication.hasCredentials() else { route = .login; return }
            try await loadOnboarding()
        } catch { await handle(error) }
    }

    func login(email: String, password: String) async {
        guard !isBusy else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            try await authentication.login(email: email.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
            route = .checking
            try await loadOnboarding()
        } catch { await handle(error) }
    }

    func submit(answers: [String: String]) async {
        guard !isBusy, let form else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            if !responseSubmitted {
                try await onboarding.submit(answers, form: form, submissionID: submissionID)
                responseSubmitted = true
            }
            try await onboarding.markCompleted()
            self.form = nil
            try await enterMain()
        } catch { await handle(error) }
    }

    func logout() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            try await authentication.logout()
            onSessionEnded?()
            home?.deactivate(); home = nil
            history?.deactivate(); history = nil
            profile?.deactivate(); profile = nil
            resetForm()
            errorMessage = nil
            route = .login
        } catch { errorMessage = "No fue posible cerrar la sesión. Intenta de nuevo." }
    }

    private func loadOnboarding() async throws {
        if try await onboarding.isCompleted() {
            resetForm()
            try await enterMain()
        } else {
            form = try await onboarding.loadForm()
            route = .onboarding
        }
    }

    private func resetForm() {
        form = nil
        responseSubmitted = false
        submissionID = UUID()
    }

    private func enterMain() async throws {
        if let makeHome {
            home?.deactivate()
            let value = try await makeHome()
            value.onAuthenticationLost = { [weak self] in
                self?.onSessionEnded?()
                self?.home?.deactivate(); self?.home = nil
                self?.history?.deactivate(); self?.history = nil
                self?.resetForm(); self?.route = .login
            }
            home = value
        }
        history?.deactivate()
        history = try await makeHistory?()
        history?.onAuthenticationLost = { [weak self] in
            self?.onSessionEnded?()
            self?.home?.deactivate(); self?.home = nil
            self?.history?.deactivate(); self?.history = nil
            self?.resetForm(); self?.route = .login
        }
        profile?.deactivate()
        profile = try await makeProfile?()
        route = .main
    }

    private func handle(_ error: Error) async {
        if (try? await authentication.hasCredentials()) == false {
            resetForm()
            route = .login
        }
        if case OnboardingError.submissionUnconfirmed = error {
            errorMessage = "No podemos confirmar el resultado del envío anterior. Las respuestas no se enviarán otra vez. Reintenta la consulta del estado o contacta al administrador para verificarlo."
            route = route == .login ? .login : .checking
        } else {
            errorMessage = "No fue posible completar la solicitud. Verifica tus datos y la conexión e intenta de nuevo."
        }
    }
}

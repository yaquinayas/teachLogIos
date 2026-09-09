//
//  teachLogApp.swift
//  teachLog
//
//  Created by Yeferson Quinayas on 9/09/26.
//

import SwiftUI

@main
struct teachLogApp: App {
    @State private var model: AppSessionModel?

    init() {
        do {
            let configuration = try APIConfiguration()
            let container = try TeachLogPersistence.makeContainer()
            let authentication = DefaultAuthenticationRepository(
                store: KeychainCredentialStore(service: Bundle.main.bundleIdentifier ?? "com.unicauca.teachLog"),
                transport: HTTPClient(), authBaseURL: configuration.authBaseURL)
            let onboarding = DefaultOnboardingRepository(authentication: authentication, configuration: configuration,
                submissions: SwiftDataOnboardingSubmissionStore(modelContainer: container))
            _model = State(initialValue: AppSessionModel(authentication: authentication, onboarding: onboarding))
        } catch {
            _model = State(initialValue: nil)
        }
    }

    var body: some Scene {
        WindowGroup {
            if let model {
                AuthenticationRootView(model: model)
            } else {
                ContentUnavailableView("Configuración no disponible", systemImage: "exclamationmark.triangle", description: Text("No fue posible iniciar TeachLog con la configuración de esta versión."))
            }
        }
    }
}

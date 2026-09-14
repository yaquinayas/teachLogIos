import SwiftUI

struct ProfileView: View {
    @Bindable var model: ProfileViewModel
    let isBusy: Bool
    let logout: () async -> Void
    @State private var confirmLogout = false

    var body: some View {
        Form {
            if let profile = model.snapshot {
                Section("Cuenta") {
                    LabeledContent("Correo", value: profile.email ?? "Correo no disponible")
                        .accessibilityIdentifier("profile.email")
                }
                Section("Estado") {
                    LabeledContent("Encuesta inicial") {
                        Text(profile.onboardingCompleted ? "Completada" : "Pendiente")
                            .accessibilityIdentifier("profile.onboarding")
                    }
                    LabeledContent("Sesiones por sincronizar", value: "\(profile.pendingSessions)")
                    LabeledContent("Sesiones que requieren revisión", value: "\(profile.sessionsRequiringReview)")
                }
                Section("Contextos docentes") {
                    if profile.contexts.isEmpty { Text("No hay contextos disponibles.").foregroundStyle(.secondary) }
                    ForEach(profile.contexts) { context in
                        VStack(alignment: .leading) {
                            Text(context.course.name)
                            Text("\(context.group.name) · \(context.period.label)").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                Section("Datos de salud") {
                    if let health = model.health {
                        LabeledContent("Disponibilidad", value: health.available ? "Disponible" : "No disponible")
                        LabeledContent("Estado", value: healthLabel(health.state))
                        LabeledContent("Última sincronización") {
                            if let date = health.lastSuccessfulSyncAt {
                                Text(date, format: .dateTime.hour().minute())
                            } else {
                                Text("Nunca sincronizado")
                            }
                        }
                        if health.available {
                            Button(health.state == .notConfigured ? "Conectar Apple Health" : "Sincronizar ahora") {
                                Task {
                                    if health.state == .notConfigured { await model.connectHealth() }
                                    else { await model.synchronizeHealth() }
                                }
                            }
                            .disabled(model.healthBusy)
                            .accessibilityIdentifier("profile.health.action")
                        }
                    }
                    if model.healthBusy { ProgressView("Sincronizando datos de salud") }
                }
            } else if model.loading { ProgressView("Cargando perfil") }
            if let error = model.errorMessage { Text(error).foregroundStyle(.red); Button("Reintentar") { Task { await model.load() } } }
            Section {
                Button("Cerrar sesión", role: .destructive) { confirmLogout = true }
                    .accessibilityIdentifier("profile.logout")
                    .disabled(isBusy)
            }
        }
        .navigationTitle("Perfil")
        .refreshable { await model.load() }
        .task { await model.load() }
        .alert("¿Cerrar sesión?", isPresented: $confirmLogout) {
            Button("Cancelar", role: .cancel) {}
            Button("Cerrar sesión", role: .destructive) { Task { await logout() } }
                .accessibilityIdentifier("profile.logout.confirm")
        } message: {
            Text("Tendrás que iniciar sesión nuevamente para acceder a tu cuenta.")
        }
    }

    private func healthLabel(_ state: HealthConnectionState) -> String {
        switch state {
        case .notConfigured: "No configurado"
        case .ready: "Listo"
        case .syncing: "Sincronizando"
        case .requiresReview: "Requiere revisión"
        }
    }
}

import SwiftUI

struct ProfileView: View {
    @Bindable var model: ProfileViewModel
    let isBusy: Bool
    let logout: () async -> Void

    var body: some View {
        Form {
            if let profile = model.snapshot {
                Section("Cuenta") {
                    LabeledContent("Correo", value: profile.username ?? "Correo no disponible")
                        .accessibilityIdentifier("profile.username")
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
            } else if model.loading { ProgressView("Cargando perfil") }
            if let error = model.errorMessage { Text(error).foregroundStyle(.red); Button("Reintentar") { Task { await model.load() } } }
            Section {
                Button("Cerrar sesión", role: .destructive) { Task { await logout() } }
                    .accessibilityIdentifier("profile.logout")
                    .disabled(isBusy)
            }
        }
        .navigationTitle("Perfil")
        .refreshable { await model.load() }
        .task { await model.load() }
    }
}

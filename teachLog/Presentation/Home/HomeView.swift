import SwiftUI
import UIKit

struct HomeView: View {
    @Bindable var model: HomeViewModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var selection: HomeViewModel.Selection = .start
    @State private var picker: ActivityPickerModel?
    @State private var confirmCompletion = false

    var body: some View {
        List {
            if let notice = model.notice { Text(notice).foregroundStyle(.green).accessibilityIdentifier("home.notice") }
            if let error = model.errorMessage { Text(error).foregroundStyle(.red) }
            if model.snapshot?.remoteVerificationPending == true {
                Text("Verificación del servidor pendiente.").font(.footnote).foregroundStyle(.secondary)
            }
            if let session = model.snapshot?.active {
                Section(session.state == .paused ? "Sesión pausada" : "Sesión activa") {
                    TimelineView(.periodic(from: .now, by: 1)) { timeline in
                        Text(duration(session.activeDuration(at: timeline.date)))
                            .font(.system(.largeTitle, design: .monospaced).bold())
                            .minimumScaleFactor(0.6).lineLimit(1)
                            .accessibilityLabel("Tiempo registrado")
                            .accessibilityValue(duration(session.activeDuration(at: timeline.date)))
                            .accessibilityIdentifier("home.timer")
                    }
                    Text("Inicio: \(session.startedAt.formatted(date: .abbreviated, time: .shortened))")
                    Text(activityName(session)).accessibilityIdentifier("home.currentActivity")
                    if session.state == .paused {
                        Button("Continuar misma actividad") { Task { await model.resume() } }
                            .disabled(session.segments.isEmpty).accessibilityIdentifier("home.resume")
                        Button("Cambiar actividad y continuar") { open(.resume) }
                    } else {
                        Button("Cambiar actividad") { open(.change) }
                        Button("Pausar") { Task { await model.pause() } }.accessibilityIdentifier("home.pause")
                    }
                    Button("Finalizar") { confirmCompletion = true }.accessibilityIdentifier("home.complete")
                    if let state = model.snapshot?.syncStates[session.id] { syncLabel(state) }
                }
                .disabled(model.isWorking)
            } else {
                Section {
                    Button("Iniciar sesión") { open(.start) }
                        .buttonStyle(.borderedProminent)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .disabled(model.isWorking || model.contexts.isEmpty || model.snapshot == nil || model.snapshot?.remoteConflict == true)
                        .accessibilityIdentifier("home.start")
                    if model.contexts.isEmpty {
                        Text("No hay contextos docentes disponibles. Actualiza la información para consultar los asignados a tu cuenta.").foregroundStyle(.secondary)
                    }
                    if model.contextsCached { Text("Contextos guardados; verificación pendiente.").font(.footnote).foregroundStyle(.secondary) }
                }
            }
            if let snapshot = model.snapshot {
                let pending = snapshot.recent.filter { $0.state == .completed && $0.unclassifiedDuration(at: Date()) > 0.001 }
                if !pending.isEmpty {
                    Section("Pendientes de clasificar") {
                        ForEach(pending) { session in
                            Text("\(session.startedAt.formatted(date: .abbreviated, time: .shortened)) · \(duration(session.unclassifiedDuration(at: Date()))) sin clasificar")
                        }
                    }
                }
                let recent = snapshot.recent.filter { $0.id != snapshot.active?.id }
                if !recent.isEmpty {
                    Section("Sesiones recientes") {
                        ForEach(recent.prefix(5)) { session in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(session.startedAt.formatted(date: .abbreviated, time: .shortened))
                                Text("\(activityName(session)) · \(duration(session.activeDuration(at: Date())))")
                                if session.state == .cancelled { Text("Cancelada").foregroundStyle(.secondary) }
                                if let state = snapshot.syncStates[session.id] { syncLabel(state) }
                            }
                        }
                    }
                }
            }
            if model.isRefreshing { ProgressView("Actualizando") }
        }
        .navigationTitle("Inicio")
        .toolbar {
            Button { Task { await model.refresh() } } label: { Label("Actualizar", systemImage: "arrow.clockwise") }
                .disabled(model.isRefreshing || model.isWorking)
        }
        .refreshable { await model.refresh() }
        .task { await model.refresh() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await model.refresh() } } }
        .onChange(of: model.notice) { _, message in
            if let message { UIAccessibility.post(notification: .announcement, argument: message) }
        }
        .alert("¿Finalizar la sesión?", isPresented: $confirmCompletion) {
            Button("Cancelar", role: .cancel) {}
            Button("Finalizar sesión") { Task { await model.complete() } }.accessibilityIdentifier("home.confirmComplete")
        } message: { Text("El tiempo registrado quedará guardado.") }
        .sheet(item: $picker) { picker in
            ActivityPickerView(model: picker) { await model.select($0, for: selection) }
        }
    }
    private func open(_ selection: HomeViewModel.Selection) {
        self.selection = selection; picker = model.picker(for: selection)
    }
    private func activityName(_ session: ActivitySession) -> String {
        guard let activity = session.segments.last?.activity else { return "Sin clasificar" }
        return model.snapshot?.activityNames[activity.id] ?? activity.name ?? "Actividad registrada"
    }
    private func duration(_ value: TimeInterval) -> String {
        let seconds = Int(max(0, value))
        return String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }
    private func syncLabel(_ state: SyncState) -> some View {
        let text: String
        switch state {
        case .pending: text = "Pendiente de sincronizar"
        case .syncing: text = "Sincronizando"
        case .synced: text = "Sincronizada"
        case .error: text = "Sincronización requiere revisión"
        }
        return Text(text).font(.footnote).foregroundStyle(.secondary)
    }
}

import SwiftUI
import UIKit

struct HomeView: View {
    @Bindable var model: HomeViewModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @State private var selection: HomeViewModel.Selection = .start
    @State private var picker: ActivityPickerModel?
    @State private var confirmCompletion = false
    @State private var recoveryEnd = Date()
    @State private var correctRecovery = false
    @State private var discardRecovery = false

    var body: some View {
        List {
            if let notice = model.notice {
                ConfirmationBanner(message: notice).accessibilityIdentifier("home.notice")
            }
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
                    TimelineView(.periodic(from: .now, by: 30)) { timeline in
                        VStack(alignment: .leading, spacing: 8) {
                        if model.needsRecovery(session, at: timeline.date) {
                            Text("Esta sesión lleva al menos cuatro horas abierta. Revisa cómo continuar.")
                            Button("Continuar") { model.continueRecovered() }.frame(minHeight: 44, alignment: .leading).accessibilityIdentifier("recovery.continue")
                            Button("Finalizar y corregir") { recoveryEnd = Date(); correctRecovery = true }.frame(minHeight: 44, alignment: .leading).accessibilityIdentifier("recovery.complete")
                            Button("Descartar sesión", role: .destructive) { discardRecovery = true }.frame(minHeight: 44, alignment: .leading).accessibilityIdentifier("recovery.discard")
                        } else {
                    if session.state == .paused {
                        Button("Continuar misma actividad") { Task { await model.resume() } }
                            .disabled(session.segments.isEmpty).frame(minHeight: 44, alignment: .leading).accessibilityIdentifier("home.resume")
                        Button("Cambiar actividad y continuar") { open(.resume) }.frame(minHeight: 44, alignment: .leading)
                    } else {
                        Button("Cambiar actividad") { open(.change) }.frame(minHeight: 44, alignment: .leading)
                        Button("Pausar") { Task { await model.pause() } }.frame(minHeight: 44, alignment: .leading).accessibilityIdentifier("home.pause")
                    }
                    Button("Finalizar") { confirmCompletion = true }.frame(minHeight: 44, alignment: .leading).accessibilityIdentifier("home.complete")
                        }
                        }.buttonStyle(.borderless).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if let state = model.snapshot?.syncStates[session.id] { syncLabel(state) }
                }
                .disabled(model.isWorking)
            } else {
                Section {
                    Button { open(.start) } label: {
                        Text("Iniciar sesión")
                            .frame(maxWidth: .infinity)
                            .foregroundStyle(colorScheme == .dark ? TeachLogColors.darkBackground : .white)
                    }
                        .buttonStyle(.borderedProminent)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .disabled(model.isWorking || model.contexts.isEmpty || model.snapshot == nil || model.snapshot?.remoteConflict == true)
                        .accessibilityIdentifier("home.start")
                    Button { model.registerPast() } label: {
                        Text("Registrar actividad pasada").frame(maxWidth: .infinity)
                    }
                        .buttonStyle(.bordered)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .disabled(!model.canRegisterPast || model.isWorking)
                        .accessibilityIdentifier("home.retrospective")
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
                            Button { model.completePending(sessionID: session.id) } label: {
                                HStack {
                                    Text("\(session.startedAt.formatted(date: .abbreviated, time: .shortened)) · \(duration(session.unclassifiedDuration(at: Date()))) sin clasificar")
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Text("Completar").foregroundStyle(.tint)
                                }
                                .frame(minHeight: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("home.pending.\(session.id)")
                        }
                    }
                }
            }
            if model.isRefreshing { ProgressView("Actualizando") }
        }
        .scrollContentBackground(.hidden)
        .background(TeachLogColors.screenBackground(for: colorScheme))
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
        .alert("¿Descartar la sesión?", isPresented: $discardRecovery) {
            Button("Cancelar", role: .cancel) {}
            Button("Descartar", role: .destructive) { Task { await model.discardRecovered() } }
        } message: { Text("Si hubo un intento de envío, se comprobará el servidor antes de registrar la cancelación. Sin conexión se conservará la sesión.") }
        .sheet(isPresented: $correctRecovery) {
            NavigationStack {
                Form {
                    DateAndTimeInput(label: "finalización", selection: $recoveryEnd, upperBound: Date(), identifier: "recovery.end")
                    Text("La hora debe ser posterior a la última actividad o pausa registrada. Después se abrirá el editor.")
                }.navigationTitle("Finalizar y corregir")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { correctRecovery = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Finalizar") { correctRecovery = false; Task { await model.completeRecovered(at: recoveryEnd) } }
                        }
                    }
            }
        }
        .sheet(item: $model.recoveryEditor, onDismiss: { Task { await model.refresh() } }) { editor in TimeEditorView(model: editor) }
        .sheet(item: $model.pendingEditor, onDismiss: { Task { await model.refresh() } }) { editor in TimeEditorView(model: editor) }
        .sheet(item: $model.retrospective, onDismiss: { Task { await model.refresh() } }) { retrospective in
            RetrospectiveView(model: retrospective, onSaved: model.retrospectiveDidSave)
        }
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

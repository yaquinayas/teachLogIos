import SwiftUI

struct HistoryView: View {
    @Bindable var model: HistoryViewModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        List {
            Text("Sesiones guardadas; se actualizan desde el servidor cuando hay conexión.").font(.footnote).foregroundStyle(.secondary)
            if let error = model.errorMessage {
                Text(error)
                Button("Reintentar") { Task { await model.load() } }
            }
            if model.sessions.isEmpty && !model.isLoading && model.errorMessage == nil {
                Text("No hay sesiones guardadas.")
            }
            let grouped = Dictionary(grouping: model.sessions) { Calendar.current.startOfDay(for: $0.startedAt) }
            ForEach(grouped.keys.sorted(by: >), id: \.self) { day in
                Section(day.formatted(date: .abbreviated, time: .omitted)) {
                    ForEach(grouped[day] ?? []) { session in
                        NavigationLink {
                            SessionHistoryDetailView(session: session, syncState: model.syncStates[session.id], activityNames: model.activityNames)
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(session.startedAt.formatted(date: .omitted, time: .shortened))
                                if let segment = session.segments.last {
                                    Text(model.activityNames[segment.id] ?? "Actividad sin nombre disponible")
                                } else { Text("Sin clasificar") }
                                Text(historyState(session.state)).font(.subheadline)
                                Text(historyClassification(session.classification(at: Date()))).font(.caption)
                                Text(historyDuration(session.activeDuration(at: Date())))
                                if let state = model.syncStates[session.id] { Text(historySync(state)).font(.caption) }
                            }
                        }.accessibilityIdentifier("history.session.\(session.id)")
                    }
                }
            }
            if model.hasMore { Button("Cargar más") { Task { await model.load(more: true) } }.disabled(model.isLoading) }
            if model.isLoading { ProgressView("Cargando historial") }
        }
        .navigationTitle("Historial")
        .task { await model.load() }
        .refreshable { await model.load() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await model.load() } } }
    }
}

private struct SessionHistoryDetailView: View {
    let session: ActivitySession
    let syncState: SyncState?
    let activityNames: [UUID: String]
    var body: some View {
        List {
            Section("Sesión") {
                Text(historyState(session.state))
                Text(historyClassification(session.classification(at: Date())))
                LabeledContent("Inicio", value: session.startedAt.formatted())
                if let end = session.endedAt { LabeledContent("Fin", value: end.formatted()) }
                LabeledContent("Tiempo registrado", value: historyDuration(session.activeDuration(at: Date())))
                if let syncState { Text(historySync(syncState)) }
                if let context = session.teachingContext {
                    Text("\(context.course.name) · \(context.group.name) · \(context.period.label)")
                }
            }
            Section("Actividades") {
                if session.segments.isEmpty { Text("Sin clasificar") }
                ForEach(session.segments) { segment in
                    VStack(alignment: .leading) {
                        Text(activityNames[segment.id] ?? "Actividad sin nombre disponible")
                        Text(segment.startedAt.formatted())
                        if let end = segment.endedAt { Text(end.formatted()) }
                        else { Text("En curso") }
                    }
                }
                let missing = session.unclassifiedDuration(at: Date())
                if missing > 0 { Text("Sin clasificar: \(historyDuration(missing))") }
            }
            Section("Pausas") {
                if session.pauses.isEmpty { Text("Sin pausas") }
                ForEach(session.pauses, id: \.startedAt) { pause in
                    Text("\(pause.startedAt.formatted()) — \(pause.endedAt?.formatted() ?? "En curso")")
                }
            }
        }
        .navigationTitle("Detalle de sesión")
        .accessibilityIdentifier("history.detail")
    }
}

private func historyDuration(_ value: TimeInterval) -> String {
    let seconds = Int(max(0, value))
    return String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
}
private func historyState(_ state: SessionState) -> String {
    switch state { case .started: "Activa"; case .paused: "Pausada"; case .completed: "Finalizada"; case .cancelled: "Cancelada" }
}
private func historySync(_ state: SyncState) -> String {
    switch state { case .pending: "Pendiente de sincronizar"; case .syncing: "Sincronizando"; case .synced: "Sincronizada"; case .error: "Sincronización requiere revisión" }
}
private func historyClassification(_ state: ClassificationState) -> String {
    switch state { case .classified: "Clasificada"; case .partiallyClassified: "Parcialmente clasificada"; case .unclassified: "Sin clasificar" }
}

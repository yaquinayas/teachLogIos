import SwiftUI

struct TimeEditorView: View {
    @Bindable var model: TimeEditorViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDiscard = false

    var body: some View {
        NavigationStack {
            List {
                if model.isBusy { ProgressView("Actualizando sesión") }
                if let error = model.errorMessage {
                    Text(error).foregroundStyle(.red).accessibilityIdentifier("editor.error")
                    Button("Reintentar") { Task { await model.load() } }
                }
                if let state = model.preparedState {
                    Section("Cambios guardados") {
                        Text(state == .error
                             ? "La sincronización requiere revisión. La sesión guardada se conserva."
                             : "Hay cambios pendientes de sincronizar. Conéctate antes de realizar otra edición.")
                        Button("Reintentar sincronización") { Task { await model.retrySync() } }
                            .accessibilityIdentifier("editor.sync")
                    }
                }
                if let draft = model.draft {
                    Section("Sesión finalizada") {
                        LabeledContent("Inicio", value: draft.startedAt.formatted())
                        LabeledContent("Fin", value: draft.endedAt.formatted())
                        if let context = draft.original.teachingContext {
                            Text("\(context.course.name) · \(context.group.name)")
                        }
                        Text("Las pausas se conservan. Selecciona un periodo para distribuir sus actividades.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Section("Distribución") {
                        ForEach(draft.periods) { period in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(model.name(for: period)).font(.headline)
                                LabeledContent("Inicio", value: period.startedAt.formatted(date: .omitted, time: .shortened))
                                LabeledContent("Fin", value: period.endedAt.formatted(date: .omitted, time: .shortened))
                                LabeledContent("Duración", value: periodDuration(period))
                                Button("Distribuir este periodo") { model.distribute(periodID: period.id) }
                                    .buttonStyle(.bordered)
                                    .disabled(!model.canDistribute(periodID: period.id))
                                    .accessibilityIdentifier("editor.period.\(period.id)")
                                if period.endedAt.timeIntervalSince(period.startedAt) < 120 {
                                    Text("Se necesitan al menos 2 minutos completos (120 segundos) para distribuir este periodo.")
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 6)
                        }
                    }
                    if !draft.original.pauses.isEmpty {
                        Section("Pausas") {
                            ForEach(draft.original.pauses, id: \.startedAt) { pause in
                                Text("\(pause.startedAt.formatted()) — \(pause.endedAt?.formatted() ?? "")")
                            }
                        }
                    }
                    Text("Cerrar conserva el borrador. Guardar cambios actualiza la sesión en este dispositivo y permite sincronizarla.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if model.preparedState == nil && !model.isBusy {
                    Button("Descartar borrador", role: .destructive) { confirmDiscard = true }
                        .accessibilityIdentifier("editor.discard")
                }
            }
            .disabled(model.isBusy)
            .navigationTitle("Editar sesión")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar") { dismiss() }.disabled(model.isBusy).accessibilityIdentifier("editor.close")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Guardar cambios") { Task { await model.save() } }
                        .disabled(!model.canSave).accessibilityIdentifier("editor.save")
                }
            }
            .task { await model.load() }
            .sheet(isPresented: distributionIsPresented) {
                if let selection = model.distribution {
                    PeriodDistributionView(selection: selection, activityNames: model.activityNames,
                                           makePicker: model.makePicker,
                                           onDraftChange: model.updateDistribution,
                                           onConfirm: model.confirm)
                }
            }
            .alert("¿Descartar el borrador?", isPresented: $confirmDiscard) {
                Button("Cancelar", role: .cancel) {}
                Button("Descartar", role: .destructive) { Task { await model.discard() } }
            } message: { Text("Se eliminarán los ajustes del borrador. La sesión finalizada se conserva.") }
            .onChange(of: model.didSave) { _, saved in if saved { dismiss() } }
            .onChange(of: model.didDiscard) { _, discarded in if discarded { dismiss() } }
        }
        .interactiveDismissDisabled(model.isBusy)
    }

    private func periodDuration(_ period: DraftActivityPeriod) -> String {
        let seconds = period.endedAt.timeIntervalSince(period.startedAt)
        if seconds < 60 { return "Menos de 1 min" }
        let minutes = Int(seconds / 60)
        return "\(minutes) min"
    }
    private var distributionIsPresented: Binding<Bool> {
        Binding(
            get: { model.distribution != nil },
            set: { if !$0 { model.distribution = nil } }
        )
    }
}

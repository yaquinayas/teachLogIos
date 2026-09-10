import SwiftUI

struct TimeEditorView: View {
    @Bindable var model: TimeEditorViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDiscard = false
    @State private var rangeStart = Date()
    @State private var rangeEnd = Date()
    @State private var editingRange = false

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
                        Button("Cambiar horario") {
                            rangeStart = draft.startedAt; rangeEnd = draft.endedAt; editingRange = true
                        }.accessibilityIdentifier("editor.range")
                        Text("Las pausas se conservan. Selecciona un periodo para distribuir sus actividades.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Section("Distribución") {
                        ForEach(draft.periods) { period in
                            Button { model.distribute(periodID: period.id) } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(model.name(for: period))
                                        .foregroundStyle(.primary)
                                    Text("\(period.startedAt.formatted(date: .omitted, time: .standard)) — \(period.endedAt.formatted(date: .omitted, time: .standard))")
                                        .font(.footnote).foregroundStyle(.secondary)
                                }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            }.buttonStyle(.plain).accessibilityIdentifier("editor.period.\(period.id)")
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
            .sheet(item: $model.distribution) { selection in
                PeriodDistributionView(selection: selection, activityNames: model.activityNames, makePicker: model.makePicker, onConfirm: model.confirm)
            }
            .sheet(isPresented: $editingRange) {
                NavigationStack {
                    Form {
                        DateAndTimeInput(label: "inicio", selection: $rangeStart, upperBound: Date(), identifier: "editor.start")
                        DateAndTimeInput(label: "fin", selection: $rangeEnd, upperBound: Date(), identifier: "editor.end")
                        Text("Zona horaria: \(TimeZone.current.identifier)").font(.footnote)
                        Text("No se recortan actividades ni pausas. Sin conexión se validan los conflictos locales; la revisión remota queda pendiente.")
                    }
                    .navigationTitle("Cambiar horario")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { editingRange = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Aplicar") {
                                Task { await model.changeRange(startedAt: rangeStart, endedAt: rangeEnd); editingRange = false }
                            }.disabled(model.isBusy)
                        }
                    }
                }.interactiveDismissDisabled(model.isBusy)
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
}

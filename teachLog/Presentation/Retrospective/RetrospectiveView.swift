import SwiftUI

struct RetrospectiveView: View {
    @Bindable var model: RetrospectiveViewModel
    let onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var confirmDiscard = false
    var body: some View {
        NavigationStack {
            Form {
                if let error = model.error { Text(error).foregroundStyle(.red) }
                Section("Inicio del registro") {
                    Picker("Contexto", selection: $model.contextID) {
                        ForEach(model.contexts) { context in Text("\(context.course.name) · \(context.group.name)").tag(Optional(context.id)) }
                    }
                    if let context = model.draft?.context ?? model.contexts.first(where: { $0.id == model.contextID }) {
                        Text("\(context.course.name) · \(context.group.name)").fixedSize(horizontal: false, vertical: true)
                    }
                    DateAndTimeInput(label: "inicio", selection: $model.selectedStart, upperBound: Date(), identifier: "retro.start")
                        .environment(\.timeZone, TimeZone(identifier: model.timeZoneID) ?? .current)
                    Picker("Hora repetida", selection: $model.occurrence) {
                        Text("Preguntar si se repite").tag(-1); Text("Primera ocurrencia").tag(0); Text("Segunda ocurrencia").tag(1)
                    }
                }.disabled(model.draft != nil)
                Section("Actividades") {
                    if let draft = model.draft {
                        ForEach(draft.periods) { period in
                            VStack(alignment: .leading) {
                                Text(period.activity?.name ?? "Actividad registrada")
                                Text("\(format(period.startedAt)) — \(format(period.endedAt))").font(.footnote)
                            }
                        }
                    }
                    TextField("Duración en minutos", text: $model.minutes).keyboardType(.decimalPad).accessibilityIdentifier("retro.minutes")
                    Button("Agregar actividad") { model.selectActivity(editLast: false) }.accessibilityIdentifier("retro.add")
                    if model.draft != nil {
                        Button("Editar última actividad") { model.selectActivity(editLast: true) }
                        Button("Eliminar última actividad", role: .destructive) { Task { await model.removeLast() } }
                    }
                }
                Text("Cerrar conserva el borrador. Sin conexión se comprueban conflictos locales; la sincronización puede requerir revisión posterior.").font(.footnote)
                if model.draft != nil { Button("Descartar borrador", role: .destructive) { confirmDiscard = true } }
            }
            .scrollContentBackground(.hidden)
            .background(TeachLogColors.screenBackground(for: colorScheme))
            .disabled(model.busy)
            .navigationTitle("Actividad pasada")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() }.disabled(model.busy) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Guardar") { Task { await model.save() } }.disabled(model.busy || model.draft == nil).accessibilityIdentifier("retro.save")
                }
            }
            .task { await model.load() }
            .sheet(item: $model.picker) { picker in ActivityPickerView(model: picker, onSelect: model.select) }
            .alert("¿Descartar el borrador?", isPresented: $confirmDiscard) {
                Button("Cancelar", role: .cancel) {}
                Button("Descartar", role: .destructive) { Task { await model.discard() } }
            }
            .onChange(of: model.didSave) { _, saved in
                if saved { onSaved(); dismiss() }
            }
        }.interactiveDismissDisabled(model.busy)
    }
    private func format(_ date: Date) -> String {
        let formatter = DateFormatter(); formatter.timeZone = TimeZone(identifier: model.timeZoneID)
        formatter.dateStyle = .medium; formatter.timeStyle = .short
        return formatter.string(from: date)
    }

}

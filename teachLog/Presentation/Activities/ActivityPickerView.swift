import SwiftUI

struct ActivityPickerView: View {
    @Bindable var model: ActivityPickerModel
    let onClose: (() -> Void)?
    let onSelect: (ActivityDefinition) async -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var submitting = false
    @State private var selectionError: String?

    init(model: ActivityPickerModel, onClose: (() -> Void)? = nil,
         onSelect: @escaping (ActivityDefinition) async -> String?) {
        self.model = model
        self.onClose = onClose
        self.onSelect = onSelect
    }

    var body: some View {
        NavigationStack {
            List {
                if model.canChangeContext {
                    Section("Contexto docente") {
                        Picker("Curso y grupo", selection: $model.contextID) {
                            Text("Seleccionar contexto").tag(UUID?.none)
                            ForEach(model.contexts) { context in
                                Text("\(context.course.name) · \(context.group.name) · \(context.period.label)")
                                    .tag(Optional(context.id))
                            }
                        }
                        .accessibilityIdentifier("activity.context")
                        if let context = model.contexts.first(where: { $0.id == model.contextID }) {
                            Text("\(context.course.name) · \(context.group.name) · \(context.period.label)")
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("activity.selectedContext")
                        }
                    }
                }
                if model.isCached { Text("Datos guardados; no fue posible actualizar el catálogo.").foregroundStyle(.secondary) }
                if let error = selectionError ?? model.errorMessage {
                    Text(error).foregroundStyle(.red)
                    Button("Reintentar") { Task { await model.load() } }
                }
                if !model.recent.isEmpty {
                    Section("Recientes") { ForEach(model.recent) { activityButton($0) } }
                }
                ForEach(model.groupedItems) { group in
                    Section(group.title) {
                        ForEach(group.activities) { activityButton($0) }
                    }
                }
                Section {
                    if model.isLoading { ProgressView("Cargando actividades") }
                    else if model.items.isEmpty && model.contextID != nil && model.errorMessage == nil {
                        Text("No hay actividades para esta búsqueda.").foregroundStyle(.secondary)
                    }
                    if model.hasMore {
                        Button("Cargar más") { Task { await model.load(reset: false) } }.disabled(model.isLoading)
                    }
                }
                Section {
                    Button("Sugerir una actividad") { model.suggest() }.disabled(!model.canSuggest)
                }
            }
            .disabled(submitting)
            .navigationTitle("Seleccionar actividad")
            .searchable(text: $model.search, prompt: "Buscar actividad")
            .toolbar { Button("Cancelar") { close() }.disabled(submitting) }
            .task(id: "\(model.contextID?.uuidString ?? "")/\(model.search)") {
                if !model.search.isEmpty {
                    do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                }
                await model.load()
            }
        }
        .interactiveDismissDisabled(submitting)
        .sheet(item: $model.suggestions) { ActivitySuggestionsView(model: $0) }
    }
    private func activityButton(_ activity: ActivityDefinition) -> some View {
        Button {
            submitting = true
            Task {
                selectionError = await onSelect(activity)
                submitting = false
                if selectionError == nil { close() }
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(activity.name).foregroundStyle(.primary)
                Text(activityDescription(activity))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("activity.\(activity.id.uuidString)")
    }
    private func activityDescription(_ activity: ActivityDefinition) -> String {
        let value = activity.description?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value, !value.isEmpty else { return "Sin descripción" }
        return value
    }
    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }
}

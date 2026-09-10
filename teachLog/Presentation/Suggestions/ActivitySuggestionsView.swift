import SwiftUI

struct ActivitySuggestionsView: View {
    @Bindable var model: ActivitySuggestionsViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section(model.editingID == nil ? "Nueva sugerencia" : "Editar sugerencia") {
                    Picker("Categoría", selection: $model.categoryID) {
                        Text("Seleccionar").tag(UUID?.none)
                        ForEach(model.categories, id: \.id) { Text($0.name).tag(Optional($0.id)) }
                    }.disabled(model.editingID != nil)
                    TextField("Nombre propuesto", text: $model.name)
                    TextField("Descripción opcional", text: $model.description, axis: .vertical)
                    Button(model.editingID == nil ? "Enviar sugerencia" : "Guardar cambios") { Task { await model.submit() } }
                        .disabled(model.busy)
                    if model.editingID != nil { Button("Cancelar edición") { model.cancelEditing() } }
                }
                if let error = model.errorMessage { Text(error).foregroundStyle(.red) }
                Section("Mis sugerencias") {
                    if model.items.isEmpty && !model.busy { Text("No hay sugerencias.").foregroundStyle(.secondary) }
                    ForEach(model.items) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(item.proposedName).font(.headline)
                            Text("\(item.category.name) · \(label(item.status))").font(.subheadline).foregroundStyle(.secondary)
                            if let comment = item.reviewComment { Text(comment).font(.footnote) }
                            HStack {
                                if item.status == .pending { Button("Editar") { model.edit(item) } }
                                if item.status == .pending || item.status == .approved {
                                    Button(item.status == .pending ? "Eliminar" : "Cancelar", role: .destructive) {
                                        Task { await model.delete(item) }
                                    }
                                }
                            }
                        }.padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("Sugerir actividad")
            .toolbar { Button("Cerrar") { dismiss() }.disabled(model.busy) }
            .task { await model.load() }
        }.interactiveDismissDisabled(model.busy)
    }

    private func label(_ status: ActivitySuggestionStatus) -> String {
        switch status { case .pending: "Pendiente"; case .approved: "Aprobada"; case .rejected: "Rechazada"; case .cancelled: "Cancelada" }
    }
}

import SwiftUI

struct OnboardingView: View {
    @Bindable var model: AppSessionModel
    let form: OnboardingForm
    @State private var answers: [String: String] = [:]

    var body: some View {
        NavigationStack {
            Form {
                Section("Encuesta inicial") {
                    ForEach(form.fields) { field in
                        let binding = Binding(get: { answers[field.id, default: ""] }, set: { answers[field.id] = $0 })
                        switch field.kind {
                        case .text:
                            VStack(alignment: .leading, spacing: 8) {
                                Text(field.label)
                                    .font(.body)
                                TextField("Respuesta", text: binding)
                                    .textFieldStyle(.roundedBorder)
                                    .accessibilityLabel(field.label)
                            }
                            .padding(.vertical, 4)
                        case .selection(let options):
                            Picker(field.label, selection: binding) {
                                Text("Seleccionar").tag("")
                                ForEach(options) { Text($0.label).tag($0.id) }
                            }
                        }
                    }
                }
                .disabled(model.isBusy || model.responseSubmitted)
                if let error = model.errorMessage { Text(error).foregroundStyle(.red) }
                Button(model.responseSubmitted ? "Confirmar encuesta enviada" : "Enviar respuestas") {
                    Task { await model.submit(answers: answers) }
                }
                .disabled(model.isBusy)
                if model.isBusy { ProgressView("Guardando") }
            }
            .navigationTitle("Bienvenida")
            .toolbar {
                Button("Cerrar sesión") { Task { await model.logout() } }
                    .disabled(model.isBusy)
            }
        }
    }
}

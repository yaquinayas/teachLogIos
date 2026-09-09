import SwiftUI

struct AuthenticationRootView: View {
    @Bindable var model: AppSessionModel
    @State private var email = ""
    @State private var password = ""
    @State private var didRestore = false

    var body: some View {
        Group {
            switch model.route {
            case .checking:
                VStack(spacing: 20) {
                    if model.isBusy { ProgressView("Cargando TeachLog") }
                    if let error = model.errorMessage {
                        Text(error)
                        Button("Reintentar") { Task { await model.restore() } }
                        Button("Cerrar sesión") { Task { await model.logout() } }
                    }
                }
                .padding()
            case .login:
                NavigationStack {
                    Form {
                        Section {
                            TextField("Correo electrónico", text: $email)
                                .textContentType(.username)
                                .keyboardType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .accessibilityIdentifier("login.email")
                            SecureField("Contraseña", text: $password)
                                .textContentType(.password)
                                .accessibilityIdentifier("login.password")
                        }
                        if let error = model.errorMessage { Text(error).foregroundStyle(.red) }
                        Button {
                            let submittedPassword = password
                            password = ""
                            Task { await model.login(email: email, password: submittedPassword) }
                        } label: {
                            HStack {
                                Text("Ingresar")
                                if model.isBusy { ProgressView() }
                            }
                        }
                        .accessibilityIdentifier("login.submit")
                        .disabled(model.isBusy || email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)
                    }
                    .navigationTitle("TeachLog")
                }
            case .onboarding:
                if let form = model.form { OnboardingView(model: model, form: form) }
            case .main:
                ContentView(model: model)
            }
        }
        .task {
            guard !didRestore else { return }
            didRestore = true
            await model.restore()
        }
    }
}

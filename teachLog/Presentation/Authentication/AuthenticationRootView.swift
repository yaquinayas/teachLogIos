import SwiftUI

struct AuthenticationRootView: View {
    @Bindable var model: AppSessionModel
    @State private var email = ""
    @State private var password = ""
    @State private var passwordVisible = false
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
                            HStack {
                                Group {
                                    if passwordVisible {
                                        TextField("Contraseña", text: $password)
                                    } else {
                                        SecureField("Contraseña", text: $password)
                                    }
                                }
                                .textContentType(.password)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .accessibilityIdentifier("login.password")

                                Button {
                                    passwordVisible.toggle()
                                } label: {
                                    Image(systemName: passwordVisible ? "eye.slash" : "eye")
                                        .frame(minWidth: 44, minHeight: 44)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(passwordVisible ? "Ocultar contraseña" : "Mostrar contraseña")
                                .accessibilityIdentifier("login.password.visibility")
                            }
                        }
                        if let error = model.errorMessage { Text(error).foregroundStyle(.red) }
                        Button {
                            let submittedPassword = password
                            password = ""
                            Task { await model.login(email: email, password: submittedPassword) }
                        } label: {
                            HStack {
                                Spacer()
                                if model.isBusy { ProgressView().tint(.white) }
                                Text(model.isBusy ? "Ingresando" : "Ingresar")
                                    .fontWeight(.semibold)
                                Spacer()
                            }
                            .frame(minHeight: 28)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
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

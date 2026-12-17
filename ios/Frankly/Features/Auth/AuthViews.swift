import SwiftUI

enum AuthRoute: Hashable {
    case register
    case forgotPassword
    /// `retryAfter` is the cooldown of a send this app witnessed. `nil` means nothing
    /// was sent, and the resend button must be live. Every route here has to pass it.
    case verify(email: String, purpose: CodePurpose, retryAfter: Int?)
    case resetPassword(ticket: String)
}

struct AuthFlowView: View {
    @State private var path: [AuthRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            LoginView(path: $path)
                .navigationDestination(for: AuthRoute.self) { route in
                    switch route {
                    case .register:
                        RegisterView(path: $path)
                    case .forgotPassword:
                        ForgotPasswordView(path: $path)
                    case let .verify(email, purpose, retryAfter):
                        VerifyCodeView(email: email, purpose: purpose, retryAfter: retryAfter, path: $path)
                    case .resetPassword(let ticket):
                        ResetPasswordView(ticket: ticket, path: $path)
                    }
                }
        }
    }
}

// MARK: - Login

struct LoginView: View {
    @Environment(Session.self) private var session
    @Binding var path: [AuthRoute]
    @State private var email = ""
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Frankly")
                        .font(.largeTitle.weight(.semibold))
                    Text("An honest look at your money.")
                        .foregroundStyle(.secondary)
                }
                .listRowBackground(Color.clear)
            }

            Section {
                TextField("Email", text: $email)
                    .textContentType(.username)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Password", text: $password)
                    .textContentType(.password)
            } footer: {
                ErrorText(message: error)
            }

            Section {
                Button {
                    Task { await submit() }
                } label: {
                    HStack {
                        Text("Sign in")
                        if busy { Spacer(); ProgressView() }
                    }
                }
                .disabled(busy || email.isEmpty || password.isEmpty)
            }

            Section {
                Button("Create an account") { path.append(.register) }
                Button("Forgot your password?") { path.append(.forgotPassword) }
            }
        }
        .navigationTitle("Sign in")
        .toolbar(.hidden, for: .navigationBar)
    }

    private func submit() async {
        busy = true
        error = nil
        defer { busy = false }
        let address = email.trimmingCharacters(in: .whitespaces)
        do {
            switch try await session.login(email: address, password: password) {
            case .signedIn:
                break // RootView switches on the session state.
            case .needsVerification(let retryAfter):
                path.append(.verify(email: address, purpose: .verify, retryAfter: retryAfter))
            }
        } catch {
            self.error = error.displayMessage
        }
    }
}

// MARK: - Register

struct RegisterView: View {
    @Environment(Session.self) private var session
    @Binding var path: [AuthRoute]
    @State private var email = ""
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                TextField("Email", text: $email)
                    .textContentType(.username)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Password (8 characters or more)", text: $password)
                    .textContentType(.newPassword)
            } footer: {
                ErrorText(message: error)
            }

            Section {
                Button {
                    Task { await submit() }
                } label: {
                    HStack {
                        Text("Create account")
                        if busy { Spacer(); ProgressView() }
                    }
                }
                .disabled(busy || email.isEmpty || password.count < 8)
            } footer: {
                Text("We'll email you a 6-digit code to confirm the address.")
            }
        }
        .navigationTitle("Create account")
    }

    private func submit() async {
        busy = true
        error = nil
        defer { busy = false }
        let address = email.trimmingCharacters(in: .whitespaces)
        do {
            let retryAfter = try await session.register(email: address, password: password)
            path.append(.verify(email: address, purpose: .verify, retryAfter: retryAfter))
        } catch {
            self.error = error.displayMessage
        }
    }
}

// MARK: - Verify code

struct VerifyCodeView: View {
    @Environment(Session.self) private var session
    let email: String
    let purpose: CodePurpose
    let retryAfter: Int?
    @Binding var path: [AuthRoute]

    @State private var code = ""
    @State private var busy = false
    @State private var error: String?
    /// Only ever the server's `detail`. This screen never claims a code was delivered.
    @State private var notice: String?
    @State private var cooldown = 0

    var body: some View {
        Form {
            Section {
                TextField("6-digit code", text: $code)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .font(.title2.monospacedDigit())
                    .onChange(of: code) { _, new in
                        let digits = String(new.filter(\.isNumber).prefix(6))
                        if digits != new { code = digits }
                    }
            } header: {
                Text(email)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if let notice { Text(notice) }
                    ErrorText(message: error)
                }
            }

            Section {
                Button {
                    Task { await submit() }
                } label: {
                    HStack {
                        Text(purpose == .verify ? "Confirm" : "Continue")
                        if busy { Spacer(); ProgressView() }
                    }
                }
                .disabled(busy || code.count != 6)

                Button(cooldown > 0 ? "Send a new code (\(cooldown)s)" : "Send a new code") {
                    Task { await resend() }
                }
                .disabled(cooldown > 0)
            }
        }
        .navigationTitle(purpose == .verify ? "Confirm your email" : "Reset password")
        .onAppear { if cooldown == 0 { cooldown = retryAfter ?? 0 } }
        .task(id: cooldown > 0) {
            while cooldown > 0 {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                cooldown -= 1
            }
        }
    }

    private func submit() async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            switch purpose {
            case .verify:
                try await session.verifySignup(email: email, code: code)
            case .reset:
                let ticket = try await session.verifyResetCode(email: email, code: code)
                path.append(.resetPassword(ticket: ticket))
            }
        } catch {
            self.error = error.displayMessage
        }
    }

    private func resend() async {
        error = nil
        do {
            let out = try await session.resendCode(email: email, purpose: purpose)
            notice = out.detail
            cooldown = out.retryAfterSeconds ?? 60
        } catch {
            self.error = error.displayMessage
        }
    }
}

// MARK: - Forgot / reset password

struct ForgotPasswordView: View {
    @Environment(Session.self) private var session
    @Binding var path: [AuthRoute]
    @State private var email = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                TextField("Email", text: $email)
                    .textContentType(.username)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } footer: {
                VStack(alignment: .leading) {
                    Text("If the address has an account, we'll email it a code.")
                    ErrorText(message: error)
                }
            }
            Section {
                Button {
                    Task { await submit() }
                } label: {
                    HStack {
                        Text("Send code")
                        if busy { Spacer(); ProgressView() }
                    }
                }
                .disabled(busy || email.isEmpty)
            }
        }
        .navigationTitle("Forgot password")
    }

    private func submit() async {
        busy = true
        error = nil
        defer { busy = false }
        let address = email.trimmingCharacters(in: .whitespaces)
        do {
            let sent = try await session.forgotPassword(email: address)
            path.append(.verify(email: address, purpose: .reset, retryAfter: sent.retryAfterSeconds))
        } catch {
            self.error = error.displayMessage
        }
    }
}

struct ResetPasswordView: View {
    @Environment(Session.self) private var session
    let ticket: String
    @Binding var path: [AuthRoute]
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?
    @State private var done: String?

    var body: some View {
        Form {
            if let done {
                Section {
                    Text(done)
                    Button("Back to sign in") { path.removeAll() }
                }
            } else {
                Section {
                    SecureField("New password (8 characters or more)", text: $password)
                        .textContentType(.newPassword)
                } footer: {
                    ErrorText(message: error)
                }
                Section {
                    Button {
                        Task { await submit() }
                    } label: {
                        HStack {
                            Text("Set password")
                            if busy { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(busy || password.count < 8)
                }
            }
        }
        .navigationTitle("New password")
        .navigationBarBackButtonHidden(done != nil)
    }

    private func submit() async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            done = try await session.resetPassword(ticket: ticket, password: password)
        } catch {
            self.error = error.displayMessage
        }
    }
}

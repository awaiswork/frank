import SwiftUI

// Log in, register, verify code, forgot and reset password: the web pages' layout and
// words (`pages/Login.tsx` and friends): the mark, a Bricolage title, one card, links
// underneath. Email and password only; Google sign-in is web-only (offering it here
// would oblige Sign in with Apple too).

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
                    Group {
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
                    .toolbarBackground(.hidden, for: .navigationBar)
                }
        }
    }
}

/// The shared frame: paper, the mark, a title, an optional lead, one card, links below.
private struct AuthPage<Content: View, Footer: View>: View {
    let title: String
    var titleSize: CGFloat = 28
    var lead: String?
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    var body: some View {
        ZStack {
            Color.paper.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 0) {
                    VStack(spacing: 4) {
                        Mark(size: 52)
                        Text(title)
                            .font(.display(titleSize, .bold, relativeTo: .largeTitle))
                            .foregroundStyle(Color.ink)
                            .multilineTextAlignment(.center)
                            .padding(.top, 10)
                        if let lead {
                            Text(lead)
                                .font(.body(14.5))
                                .foregroundStyle(Color.muted)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .padding(.bottom, 24)

                    Card { VStack(alignment: .leading, spacing: 16) { content } }

                    VStack(spacing: 8) { footer }
                        .font(.body(13))
                        .foregroundStyle(Color.muted)
                        .padding(.top, 16)
                }
                .frame(maxWidth: 400)
                .padding(.horizontal, 16)
                .padding(.vertical, 40)
                .frame(maxWidth: .infinity)
                .fadeUp()
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .tint(Color.ink)
    }
}

/// "New here? **Create an account**": muted prose with an ink link.
private struct FooterLink: View {
    var prefix: String?
    let link: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            if let prefix { Text(prefix) }
            Button(action: action) {
                Text(link).font(.body(13, .semibold)).foregroundStyle(Color.ink)
            }
            .buttonStyle(.plain)
        }
    }
}

private struct SubmitButton: View {
    let title: String
    let busyTitle: String
    let busy: Bool
    var disabled = false
    let action: () async -> Void

    var body: some View {
        Button {
            Task { await action() }
        } label: {
            Text(busy ? busyTitle : title)
        }
        .buttonStyle(.primary(fullWidth: true))
        .disabled(busy || disabled)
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
        AuthPage(title: "Frankly", titleSize: 34, lead: "Honest advice on what you can spend.") {
            Field(label: "Email") {
                FranklyTextField(placeholder: "", text: $email, keyboard: .emailAddress, contentType: .username, autocap: .never)
            }
            Field(label: "Password") {
                FranklyTextField(placeholder: "", text: $password, secure: true, contentType: .password, autocap: .never)
            }
            ErrorText(message: error)
            SubmitButton(title: "Log in", busyTitle: "Logging in…", busy: busy, disabled: email.isEmpty || password.isEmpty) {
                await submit()
            }
        } footer: {
            Button {
                path.append(.forgotPassword)
            } label: {
                Text("Forgotten your password?").font(.body(13, .semibold)).foregroundStyle(Color.ink2)
            }
            .buttonStyle(.plain)
            FooterLink(prefix: "New here?", link: "Create an account") { path.append(.register) }
        }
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
                // The password was right and the address still needs proving.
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
        AuthPage(title: "Frankly", titleSize: 34, lead: "Start tracking what you actually spend.") {
            Field(label: "Email") {
                FranklyTextField(placeholder: "", text: $email, keyboard: .emailAddress, contentType: .username, autocap: .never)
            }
            Field(label: "Password") {
                FranklyTextField(placeholder: "8 characters or more", text: $password, secure: true, contentType: .newPassword, autocap: .never)
            }
            ErrorText(message: error)
            SubmitButton(title: "Create account", busyTitle: "Creating…", busy: busy) { await submit() }
        } footer: {
            FooterLink(prefix: "Already have an account?", link: "Log in") { path.removeAll() }
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    private func submit() async {
        guard password.count >= 8 else {
            error = "Password must be at least 8 characters."
            return
        }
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
    @FocusState private var focused: Bool

    var body: some View {
        AuthPage(title: purpose == .verify ? "Check your email" : "Enter the code") {
            (Text(purpose == .verify
                  ? "I've sent a six-digit code to "
                  : "If that address has an account, a six-digit code is on its way to ")
             + Text(email).font(.body(14.5, .semibold)).foregroundColor(.ink)
             + Text(". It works for the next 10 minutes."))
                .font(.body(14.5))
                .foregroundStyle(Color.ink2)
                .lineSpacing(3)

            TextField("", text: $code, prompt: Text("000000").foregroundStyle(Color.faint))
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .multilineTextAlignment(.center)
                .tracking(10)
                .focused($focused)
                .fieldBox(height: 52, numeric: true, fontSize: 26)
                .accessibilityLabel("Six-digit code")
                .onChange(of: code) { _, new in
                    let digits = String(new.filter(\.isNumber).prefix(6))
                    if digits != new { code = digits }
                }

            ErrorText(message: error)
            if let notice, error == nil {
                Text(notice).font(.body(13)).foregroundStyle(Color.muted)
            }
            SubmitButton(
                title: purpose == .verify ? "Confirm" : "Continue",
                busyTitle: "Checking…",
                busy: busy,
                disabled: code.count != 6
            ) { await submit() }

            Button {
                Task { await resend() }
            } label: {
                Text(cooldown > 0 ? "Send another in \(cooldown)s" : "Send another code")
                    .font(.body(13.5, .semibold))
                    .underline(cooldown == 0)
                    .foregroundStyle(Color.ink2)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.plain)
            .disabled(cooldown > 0)
            .opacity(cooldown > 0 ? 0.55 : 1)
        } footer: {
            FooterLink(prefix: "Wrong address?", link: "Start again") {
                path = purpose == .reset ? [.forgotPassword] : [.register]
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            focused = true
            if cooldown == 0 { cooldown = retryAfter ?? 0 }
        }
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
            // The server's own sentence: true whether or not the address is registered.
            let out = try await session.resendCode(email: email, purpose: purpose)
            notice = out.detail
            cooldown = out.retryAfterSeconds ?? 60
        } catch {
            self.error = "I couldn't reach the server. Try again in a moment."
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
        AuthPage(title: "Reset your password") {
            Text("Tell me the address you signed up with and I'll send a code.")
                .font(.body(14.5))
                .foregroundStyle(Color.ink2)
            Field(label: "Email") {
                FranklyTextField(placeholder: "", text: $email, keyboard: .emailAddress, contentType: .username, autocap: .never)
            }
            ErrorText(message: error)
            SubmitButton(title: "Send me a code", busyTitle: "Sending…", busy: busy, disabled: email.isEmpty) {
                await submit()
            }
        } footer: {
            FooterLink(prefix: "Remembered it?", link: "Log in") { path.removeAll() }
        }
        .toolbar(.hidden, for: .navigationBar)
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
    @State private var again = ""
    @State private var busy = false
    @State private var error: String?
    @State private var done = false
    /// The ticket was refused: expired or already used.
    @State private var dead = false

    var body: some View {
        AuthPage(title: done ? "Password set" : "Choose a new password") {
            if dead {
                Text("That reset has expired. Codes last ten minutes and work once, so this one has either run out or already been used.")
                    .font(.body(15))
                    .foregroundStyle(Color.ink2)
                Button("Start again") { path = [.forgotPassword] }
                    .buttonStyle(.primary(fullWidth: true))
            } else if done {
                Text("Done. I've also signed you out everywhere else — if someone else had got in, they're out now.")
                    .font(.body(15))
                    .foregroundStyle(Color.ink2)
                Button("Sign in") { path.removeAll() }
                    .buttonStyle(.primary(fullWidth: true))
            } else {
                Field(label: "New password") {
                    FranklyTextField(placeholder: "8 characters or more", text: $password, secure: true, contentType: .newPassword, autocap: .never)
                }
                Field(label: "Again, to be sure") {
                    FranklyTextField(placeholder: "", text: $again, secure: true, contentType: .newPassword, autocap: .never)
                }
                if !again.isEmpty && again != password {
                    ErrorText(message: "Those two don't match.")
                }
                ErrorText(message: error)
                SubmitButton(
                    title: "Set my password",
                    busyTitle: "Saving…",
                    busy: busy,
                    disabled: password.count < 8 || password != again
                ) { await submit() }
            }
        } footer: {
            EmptyView()
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    private func submit() async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            _ = try await session.resetPassword(ticket: ticket, password: password)
            done = true
        } catch APIError.server(400, _, _) {
            // The server's only 400s here are an expired or already-spent ticket.
            dead = true
        } catch {
            self.error = error.displayMessage
        }
    }
}

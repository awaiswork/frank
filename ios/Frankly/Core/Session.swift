import Foundation
import Observation

/// Who is signed in, and the only place sign-in state changes.
@MainActor
@Observable
final class Session {
    enum State: Equatable {
        case launching
        case signedOut
        case signedIn(UserOut)
    }

    /// What a login attempt came to. A correct password on an unconfirmed address is
    /// not a failure: it needs a code, and the code has to be *sent from here*.
    enum LoginOutcome {
        case signedIn
        /// `retryAfter` is the cooldown of the send this call just made; the code
        /// screen seeds its countdown from it. `nil` means nothing was sent.
        case needsVerification(retryAfter: Int?)
    }

    private(set) var state: State = .launching
    private let api: APIClient

    init(api: APIClient = .shared) {
        self.api = api
        Task { [weak self] in
            await api.setOnSignedOut { [weak self] in
                await self?.markSignedOut()
            }
        }
    }

    var user: UserOut? {
        if case .signedIn(let user) = state { return user }
        return nil
    }

    /// On launch: trade the stored refresh cookie for a session, if there is one.
    func restore() async {
        guard await api.refreshSession() else {
            #if DEBUG
            // Simulator screenshots only: sign in from launch environment variables
            // (`SIMCTL_CHILD_FRANKLY_DEBUG_EMAIL` / `_PASSWORD`). Compiled out of Release.
            let env = ProcessInfo.processInfo.environment
            if let email = env["FRANKLY_DEBUG_EMAIL"], let password = env["FRANKLY_DEBUG_PASSWORD"],
               (try? await login(email: email, password: password)) != nil, user != nil {
                return
            }
            #endif
            state = .signedOut
            return
        }
        await loadUser()
    }

    func login(email: String, password: String) async throws -> LoginOutcome {
        do {
            // Always "remember me": on a phone, being signed out every day is the bug.
            let token: TokenOut = try await api.post(
                "auth/login",
                body: LoginIn(email: email, password: password, rememberMe: true),
                authed: false
            )
            await api.setAccessToken(token.accessToken)
            await loadUser()
            return .signedIn
        } catch APIError.server(403, _, true) {
            // `/auth/login` deliberately sends no code on this path, so the caller must.
            let sent: MessageOut? = try? await api.post(
                "auth/resend-code",
                body: ResendCodeIn(email: email, purpose: .verify),
                authed: false
            )
            return .needsVerification(retryAfter: sent?.retryAfterSeconds)
        }
    }

    /// Returns the cooldown of the code that was just sent.
    func register(email: String, password: String) async throws -> Int? {
        let sent: MessageOut = try await api.post(
            "auth/register", body: RegisterIn(email: email, password: password), authed: false
        )
        return sent.retryAfterSeconds
    }

    func verifySignup(email: String, code: String) async throws {
        let token: TokenOut = try await api.post(
            "auth/verify-code", body: VerifyCodeIn(email: email, code: code), authed: false
        )
        await api.setAccessToken(token.accessToken)
        await loadUser()
    }

    func resendCode(email: String, purpose: CodePurpose) async throws -> MessageOut {
        try await api.post("auth/resend-code", body: ResendCodeIn(email: email, purpose: purpose), authed: false)
    }

    func forgotPassword(email: String) async throws -> MessageOut {
        try await api.post("auth/forgot-password", body: EmailIn(email: email), authed: false)
    }

    func verifyResetCode(email: String, code: String) async throws -> String {
        let out: TicketOut = try await api.post(
            "auth/verify-reset-code", body: VerifyCodeIn(email: email, code: code), authed: false
        )
        return out.ticket
    }

    func resetPassword(ticket: String, password: String) async throws -> String {
        let out: MessageOut = try await api.post(
            "auth/reset-password", body: ResetPasswordIn(ticket: ticket, password: password), authed: false
        )
        return out.detail
    }

    func reloadUser() async {
        await loadUser()
    }

    func updateUser(_ update: UserUpdate) async throws {
        let user: UserOut = try await api.patch("me", body: update)
        state = .signedIn(user)
    }

    func logout() async {
        // Revoke server-side if we can; sign out locally regardless.
        let _: MessageOut? = try? await api.post("auth/logout", authed: false)
        await api.clearLocalSession()
        state = .signedOut
    }

    /// Ends every session on every device, not just this one: the button to reach for
    /// after "was that me?".
    func logoutEverywhere() async throws {
        let _: MessageOut = try await api.post("auth/logout-all")
        await api.clearLocalSession()
        state = .signedOut
    }

    /// Adopt a user the server just returned (after a `PATCH /me` made elsewhere).
    func adopt(_ user: UserOut) {
        if case .signedIn = state { state = .signedIn(user) }
    }

    /// Permanent. The server asks for the address typed out, as a deliberate act.
    func deleteAccount(confirmingEmail: String) async throws {
        try await api.delete("me", body: EmailIn(email: confirmingEmail))
        await api.clearLocalSession()
        state = .signedOut
    }

    private func loadUser() async {
        do {
            var user: UserOut = try await api.get("me")
            // "Today" is the user's: make sure the server knows which zone that is.
            if user.timezone == nil {
                user = (try? await api.patch("me", body: UserUpdate(timezone: TimeZone.current.identifier))) ?? user
            }
            state = .signedIn(user)
        } catch {
            if case .signedIn = state { return }
            state = .signedOut
        }
    }

    private func markSignedOut() {
        state = .signedOut
    }
}

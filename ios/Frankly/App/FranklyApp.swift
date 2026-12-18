import SwiftUI

@main
struct FranklyApp: App {
    @State private var session = Session()
    @State private var ledger = LedgerEvents()
    @State private var theme = ThemeStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(session)
                .environment(ledger)
                .environment(theme)
                .preferredColorScheme(theme.colorScheme)
                .tint(Color.ink)
                .font(.body(16))
        }
    }
}

/// Bumped whenever money changes, so every screen showing a figure reloads it.
/// Screens never patch their own copies: the server's numbers are the only numbers.
@MainActor
@Observable
final class LedgerEvents {
    private(set) var version = 0
    func changed() { version += 1 }
}

struct RootView: View {
    @Environment(Session.self) private var session
    /// Decided once per sign-in, not on every render: step one saves the income, which
    /// would otherwise end setup the moment it is entered.
    @State private var onboardingFor: String?

    var body: some View {
        Group {
            switch session.state {
            case .launching:
                LaunchView()
                    .task { await session.restore() }
            case .signedOut:
                AuthFlowView()
            case .signedIn(let user):
                if onboardingFor == user.id {
                    OnboardingView(user: user) { onboardingFor = nil }
                        .environment(\.currency, user.currency)
                } else {
                    AppShell(user: user)
                        .environment(\.currency, user.currency)
                }
            }
        }
        .animation(.frankly(0.35), value: session.state)
        .onChange(of: session.user?.id, initial: true) {
            onboardingFor = session.user.flatMap { Onboarding.isNeeded(for: $0) ? $0.id : nil }
        }
    }
}

struct LaunchView: View {
    var body: some View {
        ZStack {
            Color.paper.ignoresSafeArea()
            VStack(spacing: 18) {
                Mark(size: 56)
                WakingUpProgress()
            }
        }
    }
}

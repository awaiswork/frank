import SwiftUI

@main
struct FranklyApp: App {
    @State private var session = Session()
    @State private var ledger = LedgerEvents()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(session)
                .environment(ledger)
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

    var body: some View {
        Group {
            switch session.state {
            case .launching:
                LaunchView()
                    .task { await session.restore() }
            case .signedOut:
                AuthFlowView()
            case .signedIn(let user):
                if Onboarding.isNeeded(for: user) {
                    OnboardingView(user: user)
                } else {
                    MainTabView(user: user)
                }
            }
        }
        .animation(.default, value: session.state)
    }
}

struct LaunchView: View {
    var body: some View {
        VStack(spacing: 16) {
            Text("Frankly")
                .font(.largeTitle.weight(.semibold))
            WakingUpProgress()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

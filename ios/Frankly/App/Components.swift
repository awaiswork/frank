import Network
import SwiftUI

/// What a screen's data is doing. No `.stale` case: nothing is shown from a cache.
enum Loadable<Value> {
    case loading
    case loaded(Value)
    case failed(String)

    var value: Value? {
        if case .loaded(let v) = self { return v }
        return nil
    }

    var error: String? {
        if case .failed(let m) = self { return m }
        return nil
    }
}

/// A spinner that admits when the wait is a cold start. Render's free tier sleeps and
/// takes ~30s to wake, which otherwise looks exactly like the app hanging.
struct WakingUpProgress: View {
    var label: String?
    @State private var slow = false

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                RingSpinner()
                if let label {
                    Text(label).font(.body(15)).foregroundStyle(Color.muted)
                }
            }
            if slow {
                Text("Waking up the server… this can take up to 30 seconds.")
                    .font(.body(13))
                    .foregroundStyle(Color.muted)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                    .transition(.opacity)
            }
        }
        .task {
            try? await Task.sleep(for: .seconds(4))
            withAnimation(.frankly()) { slow = true }
        }
    }
}

/// A whole screen that couldn't load: say so, with a way out. Never an empty screen,
/// which would read as "no money" (a claim, and a false one).
struct ErrorStateView: View {
    let message: String
    let retry: () async -> Void

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Text("Couldn't load this").font(.body(15, .semibold)).foregroundStyle(Color.ink)
                RetryLine(message: message, retry: retry)
            }
        }
    }
}

/// A screen body that is loading, failed, or ready.
struct LoadableView<Value, Content: View>: View {
    let state: Loadable<Value>
    let retry: () async -> Void
    @ViewBuilder var content: (Value) -> Content

    var body: some View {
        switch state {
        case .loading:
            WakingUpProgress()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
        case .failed(let message):
            ErrorStateView(message: message, retry: retry)
        case .loaded(let value):
            content(value)
        }
    }
}

extension Error {
    /// The text to show for any thrown error.
    var displayMessage: String {
        (self as? LocalizedError)?.errorDescription ?? "Something went wrong. Try again."
    }
}

extension View {
    /// Shows `message` in an alert while it is non-nil; dismissing clears it.
    func errorAlert(_ message: Binding<String?>) -> some View {
        alert(
            "Couldn't do that",
            isPresented: Binding(get: { message.wrappedValue != nil }, set: { if !$0 { message.wrappedValue = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }

    /// The standard page: scrolls, pulls to refresh, 16pt gutters, fades up on entry.
    func pageScroll(refresh: @escaping @Sendable () async -> Void) -> some View {
        ScrollView {
            self
                .padding(.horizontal, 16)
                .padding(.top, 20)
                .padding(.bottom, 32)
                .fadeUp()
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await refresh() }
    }
}

// MARK: - Connectivity

/// Whether the device has a route to the internet, for the offline banner.
@MainActor
@Observable
final class Connectivity {
    private(set) var online = true
    private let monitor = NWPathMonitor()

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let up = path.status == .satisfied
            Task { @MainActor in self?.online = up }
        }
        monitor.start(queue: DispatchQueue(label: "frankly.connectivity"))
    }

    deinit { monitor.cancel() }
}

/// Says the connection is gone, above whatever the screen managed to load. Nothing is
/// cached, so offline the app has nothing to show, and without this line that reads as
/// "no money" — a claim, and a false one.
struct OfflineBanner: View {
    var body: some View {
        Text("You're offline. Frankly won't show you an old figure instead — this will fill in when you're back.")
            .font(.body(13.5))
            .foregroundStyle(Color.ink2)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.inset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.line2))
            .accessibilityAddTraits(.updatesFrequently)
    }
}

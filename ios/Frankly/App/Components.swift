import SwiftUI

/// What a screen's data is doing. No `.stale` case: nothing is shown from a cache.
enum Loadable<Value> {
    case loading
    case loaded(Value)
    case failed(String)
}

/// A spinner that admits when the wait is a cold start. Render's free tier sleeps
/// and takes ~30s to wake, which otherwise looks exactly like the app hanging.
struct WakingUpProgress: View {
    @State private var slow = false

    var body: some View {
        VStack(spacing: 10) {
            ProgressView()
            if slow {
                Text("Waking up the server… this can take up to 30 seconds.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
        }
        .task {
            try? await Task.sleep(for: .seconds(4))
            slow = true
        }
    }
}

struct ErrorStateView: View {
    let message: String
    let retry: () async -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Couldn't load this", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            Button("Try again") { Task { await retry() } }
                .buttonStyle(.borderedProminent)
        }
    }
}

/// A form's inline error line.
struct ErrorText: View {
    let message: String?

    var body: some View {
        if let message {
            Text(message)
                .font(.footnote)
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension Mood {
    var color: Color {
        switch self {
        case .go: .green
        case .wait: .orange
        case .over: .red
        case .unknown: .gray
        }
    }

    var label: String {
        switch self {
        // Same words as `moodLabel` in frontend/src/lib/mood.ts.
        case .go: "on track"
        case .wait: "ease off"
        case .over: "over"
        case .unknown: "set up"
        }
    }
}

extension Color {
    /// A category's `#RRGGBB`, or grey when it has none.
    init(hex: String?) {
        guard let hex, hex.count == 7, hex.hasPrefix("#"),
              let value = UInt32(hex.dropFirst(), radix: 16)
        else {
            self = .gray
            return
        }
        self = Color(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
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
}

import SwiftUI

/// What the capture sheet is for: a new entry, or editing one.
enum CaptureRequest: Identifiable, Sendable {
    case new
    case edit(TransactionOut)

    var id: String {
        switch self {
        case .new: "new"
        case .edit(let tx): tx.id
        }
    }
}

/// Opens the one capture sheet. Screens call this; they never present their own,
/// so there is never a second sheet stacked on the first (the `useCapture` rule).
struct OpenCaptureAction: Sendable {
    let open: @MainActor @Sendable (CaptureRequest) -> Void
    @MainActor func callAsFunction(_ request: CaptureRequest = .new) { open(request) }
}

private struct OpenCaptureKey: EnvironmentKey {
    static let defaultValue = OpenCaptureAction { _ in }
}

extension EnvironmentValues {
    var openCapture: OpenCaptureAction {
        get { self[OpenCaptureKey.self] }
        set { self[OpenCaptureKey.self] = newValue }
    }
}

struct MainTabView: View {
    let user: UserOut
    @State private var capture: CaptureRequest?

    var body: some View {
        TabView {
            NavigationStack { HomeView(user: user) }
                .tabItem { Label("Today", systemImage: "sun.max") }
            NavigationStack { TransactionsView(user: user) }
                .tabItem { Label("Entries", systemImage: "list.bullet") }
            NavigationStack { BudgetsView(user: user) }
                .tabItem { Label("Budgets", systemImage: "chart.bar") }
            NavigationStack { SettingsView(user: user) }
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
        .environment(\.openCapture, OpenCaptureAction { capture = $0 })
        .sheet(item: $capture) { request in
            TransactionFormView(user: user, request: request)
        }
    }
}

/// The toolbar "+" every money screen carries.
struct AddEntryButton: View {
    @Environment(\.openCapture) private var openCapture

    var body: some View {
        Button {
            openCapture(.new)
        } label: {
            Label("Add entry", systemImage: "plus")
        }
    }
}

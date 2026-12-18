import SwiftUI

// The web app's *mobile* layout (`components/Layout.tsx` below `lg`): a top bar with the
// wordmark and the theme toggle, a bottom bar with logging as its centre of gravity, and
// the rest of the navigation in a "More" sheet so the bar stays at five slots.

enum Screen: String, Hashable, CaseIterable {
    case home, activity, budgets
    case advisor, wealth, lending, recurring, goals, insight, settings

    var title: String {
        switch self {
        case .home: "Home"
        case .activity: "Activity"
        case .budgets: "Budgets"
        case .advisor: "Ask Frankly"
        case .wealth: "Wealth"
        case .lending: "Lending"
        case .recurring: "Repeating"
        case .goals: "Goals"
        case .insight: "Insight"
        case .settings: "Settings"
        }
    }

    /// SF Symbols standing in for the web's stroke icons, at the same 18pt.
    var icon: String {
        switch self {
        case .home: "house"
        case .activity: "list.bullet"
        case .budgets: "chart.bar"
        case .advisor: "bubble.left"
        case .wealth: "creditcard"
        case .lending: "arrow.left.arrow.right"
        case .recurring: "arrow.triangle.2.circlepath"
        case .goals: "target"
        case .insight: "chart.line.uptrend.xyaxis"
        case .settings: "gearshape"
        }
    }
}

// MARK: - Capture (one sheet, owned here)

/// What the capture sheet should open on. `refund` prefills from the purchase being
/// refunded, like the web's `capture.open({ kind: 'refund', … })`.
struct CapturePrefill: Sendable, Equatable {
    var kind: TxKind = .expense
    var amountCents: Int64?
    var categoryId: String?
    var accountId: String?
    var description: String?
}

enum CaptureRequest: Identifiable, Sendable {
    case new(CapturePrefill)
    case edit(TransactionOut)

    var id: String {
        switch self {
        case .new: "new"
        case .edit(let tx): "edit-\(tx.id)"
        }
    }
}

/// Opens the one capture sheet. Screens call this; they never present their own, so
/// there is never a second sheet stacked on the first (the `useCapture` rule).
struct OpenCaptureAction: Sendable {
    let open: @MainActor @Sendable (CaptureRequest) -> Void
    @MainActor func callAsFunction(_ request: CaptureRequest = .new(CapturePrefill())) { open(request) }
}

private struct OpenCaptureKey: EnvironmentKey {
    static let defaultValue = OpenCaptureAction { _ in }
}

/// Moves the shell to another screen (Home's "Add your income" → Settings).
struct NavigateAction: Sendable {
    let go: @MainActor @Sendable (Screen) -> Void
    @MainActor func callAsFunction(_ screen: Screen) { go(screen) }
}

private struct NavigateKey: EnvironmentKey {
    static let defaultValue = NavigateAction { _ in }
}

extension EnvironmentValues {
    var openCapture: OpenCaptureAction {
        get { self[OpenCaptureKey.self] }
        set { self[OpenCaptureKey.self] = newValue }
    }

    var navigate: NavigateAction {
        get { self[NavigateKey.self] }
        set { self[NavigateKey.self] = newValue }
    }
}

// MARK: - Shared stores

/// Today's note, and with it the mood. One source: the note card, the mood chip and the
/// ambient glow all read this, so they cannot disagree (the "one mood source" rule).
/// Reloaded whenever money changes.
@MainActor
@Observable
final class DailyStore {
    private(set) var note: DailyNoteOut?
    private(set) var failed = false
    private(set) var loading = true

    /// `unknown` until the server says otherwise — never a cheerful default.
    var mood: Mood { note?.mood ?? .unknown }

    func load() async {
        do {
            note = try await APIClient.shared.get("advisor/daily")
            failed = false
        } catch {
            failed = note == nil
        }
        loading = false
    }
}

/// Which optional features this deployment has on. Off unless the server says on:
/// the AI features cost money and ship off in production.
@MainActor
@Observable
final class FeaturesStore {
    private(set) var features = FeaturesOut.allOff

    /// Per caller: Ask Frankly can be on for one account and off for the rest, so the
    /// answer must come from who is asking (`/me/features`), never the anonymous one.
    func load() async {
        features = .allOff
        if let f: FeaturesOut = try? await APIClient.shared.get("me/features") { features = f }
    }
}

// MARK: - Shell

struct AppShell: View {
    let user: UserOut

    @Environment(LedgerEvents.self) private var ledger
    @Environment(Session.self) private var session
    @State private var screen: Screen = {
        #if DEBUG
        if let raw = ProcessInfo.processInfo.environment["FRANKLY_DEBUG_SCREEN"], let s = Screen(rawValue: raw) { return s }
        #endif
        return .home
    }()
    @State private var capture: CaptureRequest?
    @State private var moreOpen = false
    @State private var daily = DailyStore()
    @State private var featureStore = FeaturesStore()
    @State private var connectivity = Connectivity()

    var body: some View {
        ZStack {
            PaperBackground(mood: daily.mood)

            content
                .id(screen)
                .transition(.opacity)
                .safeAreaInset(edge: .top, spacing: 0) {
                    VStack(spacing: 0) {
                        TopBar()
                        if !connectivity.online {
                            OfflineBanner().padding(.horizontal, 16).padding(.top, 10)
                        }
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    TabBar(screen: screen, select: select, add: { capture = .new(CapturePrefill()) }, more: { moreOpen = true })
                }
        }
        .environment(daily)
        .environment(featureStore)
        .environment(\.openCapture, OpenCaptureAction { capture = $0 })
        .environment(\.navigate, NavigateAction { select($0) })
        .task(id: user.id) { await featureStore.load() }
        .task(id: ledger.version) { await daily.load() }
        .sheet(item: $capture) { request in
            CaptureSheet(user: user, request: request)
                .environment(\.currency, user.currency)
                .franklySheet()
        }
        .sheet(isPresented: $moreOpen) {
            MoreSheet(user: user, advisor: featureStore.features.advisor) { picked in
                moreOpen = false
                select(picked)
            } signOut: {
                moreOpen = false
                Task { await session.logout() }
            }
            .franklySheet(detents: [.medium, .large])
        }
    }

    @ViewBuilder
    private var content: some View {
        switch screen {
        case .home: HomeView(user: user)
        case .activity: ActivityView(user: user)
        case .budgets: BudgetsView(user: user)
        case .advisor: AdvisorView(user: user)
        case .wealth: WealthView(user: user)
        case .lending: LendingView(user: user)
        case .recurring: RecurringView(user: user)
        case .goals: GoalsView(user: user)
        case .insight: InsightView(user: user)
        case .settings: SettingsView(user: user)
        }
    }

    private func select(_ next: Screen) {
        // Ask Frankly only exists when the server has it on.
        if next == .advisor && !featureStore.features.advisor { return }
        withAnimation(.frankly(0.25)) { screen = next }
    }
}

extension View {
    /// Sheets the web way: `surface`, 22pt top corners, a soft dimmer behind.
    func franklySheet(detents: Set<PresentationDetent> = [.large]) -> some View {
        self
            .presentationDetents(detents)
            .presentationBackground(Color.surface)
            .presentationCornerRadius(Radius.sheet)
            .presentationDragIndicator(.visible)
    }
}

/// Wordmark on the left, the light/dark toggle on the right, paper glass behind.
private struct TopBar: View {
    @Environment(ThemeStore.self) private var theme

    var body: some View {
        HStack {
            Wordmark(size: 22)
            Spacer()
            Button {
                withAnimation(.frankly(0.3)) { theme.toggle() }
            } label: {
                Image(systemName: theme.mode == .dark ? "sun.max" : "moon")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color.ink2)
                    .frame(width: 44, height: 44)
                    .background(Color.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.line))
            }
            .buttonStyle(.tap)
            .accessibilityLabel(theme.mode == .dark ? "Switch to light" : "Switch to dark")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background {
            Rectangle().fill(.ultraThinMaterial)
                .overlay(Color.paper.opacity(0.85))
                .ignoresSafeArea(edges: .top)
        }
        .overlay(alignment: .bottom) { Hairline() }
    }
}

/// Home · Activity · (+) · Budgets · More, with the raised ink button in the middle.
private struct TabBar: View {
    let screen: Screen
    let select: (Screen) -> Void
    let add: () -> Void
    let more: () -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            tab(.home, label: "Home")
            tab(.activity, label: "Activity")
            Button(action: add) {
                Image(systemName: "plus")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(Color.paper)
                    .frame(width: 56, height: 56)
                    .background(Color.ink, in: Circle())
                    .shadow(color: .black.opacity(0.35), radius: 12, y: 8)
            }
            .buttonStyle(.tap)
            .offset(y: -18)
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Log an expense")
            tab(.budgets, label: "Budgets")
            Button(action: more) {
                item(icon: "ellipsis", label: "More", active: !([.home, .activity, .budgets] as [Screen]).contains(screen))
            }
            .buttonStyle(.tap)
            .frame(maxWidth: .infinity)
        }
        .padding(.top, 2)
        .background {
            // The top hairline belongs to the bar's background, so the raised (+) button
            // sits in front of it rather than being struck through, as on the web.
            Rectangle().fill(.ultraThinMaterial)
                .overlay(Color.paper.opacity(0.9))
                .overlay(alignment: .top) { Hairline() }
                .ignoresSafeArea(edges: .bottom)
        }
    }

    private func tab(_ target: Screen, label: String) -> some View {
        Button { select(target) } label: {
            item(icon: target.icon, label: label, active: screen == target)
        }
        .buttonStyle(.tap)
        .frame(maxWidth: .infinity)
        .accessibilityAddTraits(screen == target ? .isSelected : [])
    }

    private func item(icon: String, label: String, active: Bool) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .medium))
                .frame(width: 22, height: 22)
            Text(label).font(.body(10.5, .semibold, relativeTo: .caption2))
        }
        .foregroundStyle(active ? Color.ink : Color.muted)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}

/// The rest of the navigation, with the month's progress on top and Sign out at the end.
private struct MoreSheet: View {
    let user: UserOut
    let advisor: Bool
    let pick: (Screen) -> Void
    let signOut: () -> Void

    var body: some View {
        let progress = CalendarDate.monthProgress(user.timezone)
        let month = CalendarDate.monthLabel(CalendarDate.currentMonth(user.timezone))
        let items: [Screen] = (advisor ? [.advisor] : []) + [.wealth, .lending, .recurring, .goals, .insight, .settings]

        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    SectionLabel("This month")
                    Text("\(month) · \(progress.left) days left")
                        .font(.num(15, .semibold))
                        .foregroundStyle(Color.ink)
                }
                .padding(.bottom, 12)

                ForEach(Array(items.enumerated()), id: \.element) { index, item in
                    Button { pick(item) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: item.icon)
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(Color.muted)
                                .frame(width: 20)
                            Text(item.title).font(.body(15, .semibold)).foregroundStyle(Color.ink)
                            Spacer()
                        }
                        .padding(.vertical, 14)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.tap)
                    if index < items.count - 1 { Hairline() }
                }

                Button("Sign out", action: signOut)
                    .buttonStyle(.secondary(fullWidth: true))
                    .padding(.top, 12)
            }
            .padding(.horizontal, 16)
            .padding(.top, 24)
            .padding(.bottom, 16)
        }
    }
}

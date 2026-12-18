import SwiftUI

// The reader's reporting currency, set once at the shell from `/me` so the dozens of
// places that print an amount don't each need the user. Same idea as `useMoney()`.
private struct CurrencyKey: EnvironmentKey {
    static let defaultValue = "EUR"
}

extension EnvironmentValues {
    var currency: String {
        get { self[CurrencyKey.self] }
        set { self[CurrencyKey.self] = newValue }
    }
}

/// `<Money>`: a figure in the reporting currency, in Space Grotesk with tabular digits.
struct MoneyText: View {
    enum Tone { case `default`, go, over, muted, faint }

    let cents: Int64
    var signed = false
    var symbol = true
    var tone: Tone = .default
    var size: CGFloat = 15
    var weight: Face.Weight = .semibold
    @Environment(\.currency) private var currency

    var body: some View {
        Text(Money.format(cents, currency: currency, signed: signed, symbol: symbol))
            .font(.num(size, weight))
            .foregroundStyle(color)
            .lineLimit(1)
            .accessibilityLabel(Money.spoken(cents, currency: currency, signed: signed))
    }

    private var color: Color {
        switch tone {
        case .default: .ink
        case .go: .go
        case .over: .over
        case .muted: .muted
        case .faint: .faint
        }
    }
}

/// The one big figure: whole units large, decimals and mark small and raised, the mark
/// on whichever side the currency writes it (`HeroAmount` in `pages/Home.tsx`).
struct HeroAmount: View {
    let cents: Int64
    var size: CGFloat = 56
    @Environment(\.currency) private var currency

    var body: some View {
        let parts = Money.parts(cents, currency: currency)
        let convention = Money.convention(for: currency)
        let mark = Text(convention.mark)
            .font(.num(size * (convention.lead ? 0.5 : 0.4286), .medium, relativeTo: .largeTitle))
            .foregroundStyle(Color.muted)

        HStack(alignment: .top, spacing: 2) {
            if convention.lead { mark.padding(.top, size * 0.09).padding(.trailing, 2) }
            Text((parts.negative ? Money.minus : "") + parts.whole)
                .font(.num(size, .semibold, relativeTo: .largeTitle))
                .tracking(-size * 0.03)
                .foregroundStyle(parts.negative ? Color.over : Color.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.4)
            Text(convention.decimal + parts.fraction)
                .font(.num(size * 0.5, .semibold, relativeTo: .largeTitle))
                .foregroundStyle(Color.ink2)
                .padding(.top, size * 0.11)
            if !convention.lead { mark.padding(.top, size * 0.125).padding(.leading, 4) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Money.spoken(cents, currency: currency))
    }
}

/// `useCountUp`: eases an amount toward its new value over 750ms (cubic ease-out).
/// Settles instantly on first appearance and under Reduce Motion, so only a *change*
/// ticks. Interpolation is done on integer cents, and the last frame is the target
/// itself, so the figure it lands on is exact.
struct CountingHero: View {
    let cents: Int64
    var size: CGFloat = 56
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var from: Int64?
    @State private var start: Date?
    @State private var settled: Int64?

    var body: some View {
        TimelineView(.animation(paused: start == nil)) { context in
            HeroAmount(cents: value(at: context.date), size: size)
        }
        .onAppear { settled = cents }
        .onChange(of: cents) { old, new in
            guard !reduceMotion else { settled = new; return }
            from = settled ?? old
            start = .now
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(760))
                if self.cents == new {
                    settled = new
                    start = nil
                }
            }
        }
    }

    private func value(at now: Date) -> Int64 {
        guard let start, let from else { return settled ?? cents }
        let t = min(max(now.timeIntervalSince(start) / 0.75, 0), 1)
        if t >= 1 { return cents }
        let eased = 1 - pow(1 - t, 3)
        let delta = Double(cents - from) * eased
        return from + Int64(delta.rounded())
    }
}

// MARK: - Category colour

/// Which token a category draws in. Resolution order is `lib/categoryColor.ts`'s:
/// by name for the seeded seven → by stored hex for the palette → the hex itself →
/// muted. Kept as data so the rule can be unit-tested without drawing anything.
enum CategoryTone: Equatable, Sendable {
    case grocery, dining, transport, fun, bills, savings, health, income
    case custom(String)
    case none

    static let byName: [String: CategoryTone] = [
        "groceries": .grocery, "eating out": .dining, "dining": .dining,
        "transport": .transport, "fun": .fun, "bills": .bills, "health": .health,
        "income": .income, "savings": .savings,
    ]

    /// The light-theme hexes from the design system: what `app/seed.py` writes and the
    /// colour picker offers.
    static let byHex: [String: CategoryTone] = [
        "#9bc85f": .grocery, "#e8995a": .dining, "#62b0ce": .transport, "#db85c6": .fun,
        "#9c97b4": .bills, "#e7c24b": .savings, "#e58ba0": .health, "#63c68c": .income,
    ]

    /// What the picker offers, in the design system's order.
    static let palette: [String] = [
        "#9BC85F", "#E8995A", "#62B0CE", "#DB85C6", "#9C97B4", "#E7C24B", "#E58BA0", "#63C68C",
    ]

    static func resolve(name: String?, hex: String?) -> CategoryTone {
        if let name, let tone = byName[name.trimmingCharacters(in: .whitespaces).lowercased()] {
            return tone
        }
        if let hex, hex.count == 7, hex.hasPrefix("#"), UInt32(hex.dropFirst(), radix: 16) != nil {
            return byHex[hex.lowercased()] ?? .custom(hex)
        }
        return .none
    }

    var color: Color {
        switch self {
        case .grocery: .catGrocery
        case .dining: .catDining
        case .transport: .catTransport
        case .fun: .catFun
        case .bills: .catBills
        case .savings: .catSavings
        case .health: .catHealth
        case .income: .go
        case .custom(let hex): Color(hex: hex) ?? .muted
        case .none: .muted
        }
    }
}

func categoryColor(_ name: String?, _ hex: String? = nil) -> Color {
    CategoryTone.resolve(name: name, hex: hex).color
}

/// A rounded-square initial tile tinted to the category colour.
struct CategoryAvatar: View {
    let initial: String
    let category: String?
    var color: String?
    var size: CGFloat = 38

    var body: some View {
        let tint = categoryColor(category, color)
        Text(initial)
            .font(.body(size * 0.4, .bold, relativeTo: .callout))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: (size * 0.26).rounded(), style: .continuous))
            .accessibilityHidden(true)
    }
}

// MARK: - Bars

/// Time-aware budget bar. The fill colour is factual, not an alarm: on pace → go,
/// ahead of pace → wait, over → over. A 2pt marker sits at the month's elapsed share.
struct BudgetBar: View {
    let spentFraction: Double
    let elapsedFraction: Double
    let onTrack: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var grown = false

    var body: some View {
        let fill = min(max(spentFraction, 0), 1)
        let marker = min(max(elapsedFraction, 0), 1)
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.inset)
                Capsule()
                    .fill(color)
                    .frame(width: geo.size.width * fill)
                    .scaleEffect(x: grown || reduceMotion ? 1 : 0, y: 1, anchor: .leading)
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color.ink2.opacity(0.6))
                    .frame(width: 2, height: 12)
                    .offset(x: geo.size.width * marker - 1)
            }
        }
        .frame(height: 8)
        .onAppear { withAnimation(.frankly(0.8)) { grown = true } }
        .accessibilityElement()
        .accessibilityLabel("\(Int((spentFraction * 100).rounded()))% used, \(Int((elapsedFraction * 100).rounded()))% of the month gone")
    }

    private var color: Color {
        if spentFraction >= 1 { return .over }
        if !onTrack { return .wait }
        return .go
    }
}

/// A plain progress track (goals, movers) that grows in.
struct ProgressTrack: View {
    let fraction: Double
    var color: Color
    var height: CGFloat = 8
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var grown = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.inset)
                Capsule()
                    .fill(color)
                    .frame(width: geo.size.width * min(max(fraction, 0), 1))
                    .scaleEffect(x: grown || reduceMotion ? 1 : 0, y: 1, anchor: .leading)
            }
        }
        .frame(height: height)
        .onAppear { withAnimation(.frankly(0.8)) { grown = true } }
    }
}

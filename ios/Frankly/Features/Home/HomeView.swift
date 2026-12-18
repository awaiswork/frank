import SwiftUI

/// Home (`pages/Home.tsx`): the daily note, the safe-to-spend hero, logging, the last few
/// entries and a glance at budgets.
struct HomeView: View {
    let user: UserOut

    @Environment(LedgerEvents.self) private var ledger
    @Environment(DailyStore.self) private var daily
    @Environment(FeaturesStore.self) private var features
    @Environment(\.openCapture) private var openCapture

    @State private var insights: Loadable<InsightsSummaryOut> = .loading
    @State private var budgets: [BudgetActualOut]?
    @State private var recent: [TransactionOut]?
    @State private var categories: [String: CategoryOut] = [:]

    private var month: String { CalendarDate.currentMonth(user.timezone) }

    var body: some View {
        VStack(spacing: 18) {
            DailyNoteCard(timezone: user.timezone)
            HeroCard(state: insights, timezone: user.timezone) { await load() }

            if features.features.nlCapture {
                SentenceCapture(user: user)
            } else {
                Button("Log an expense") { openCapture() }
                    .buttonStyle(.primary(height: 48, fullWidth: true))
            }

            RecentCard(items: recent, categories: categories, timezone: user.timezone)
            BudgetsGlance(budgets: budgets)
        }
        .pageScroll { await reloadAll() }
        .task(id: ledger.version) { await load() }
    }

    private func reloadAll() async {
        async let note: Void = daily.load()
        async let rest: Void = load()
        _ = await (note, rest)
    }

    private func load() async {
        async let s = API.insights(month: month)
        async let b = API.budgets(month: month)
        async let t = API.transactions(month: month)
        async let c = API.categories()
        do {
            insights = .loaded(try await s)
        } catch {
            insights = .failed("Couldn't reach the server.")
        }
        budgets = try? await b
        recent = (try? await t).map { Array($0.items.prefix(5)) }
        if let list = try? await c { categories = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) }) }
    }
}

// MARK: - Daily note

/// Frankly's daily check-in: one opinionated line grounded in today's numbers, the day's
/// mood and a quiet streak. The mood is the server's, from `DailyStore`.
struct DailyNoteCard: View {
    let timezone: String?
    @Environment(DailyStore.self) private var daily

    var body: some View {
        let mood = daily.mood
        Card(wash: mood.color) {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(CalendarDate.greeting(timezone))
                            .font(.body(13, .medium))
                            .foregroundStyle(Color.muted)
                        Text(CalendarDate.longToday(timezone))
                            .font(.display(19))
                            .tracking(-0.19)
                            .foregroundStyle(Color.ink2)
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 8) {
                        if let streak = daily.note?.streak, streak >= 2 {
                            StreakChip(days: streak, color: mood.color)
                        }
                        MoodChip(mood: mood)
                    }
                }

                if daily.loading && daily.note == nil {
                    HStack(spacing: 10) {
                        RingSpinner()
                        Text("Reading your numbers…").font(.body(15)).foregroundStyle(Color.muted)
                    }
                } else if let note = daily.note {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(note.headline)
                            .font(.display(23, relativeTo: .title2))
                            .tracking(-0.46)
                            .lineSpacing(1)
                            .foregroundStyle(mood.color)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(note.note)
                            .font(.body(15.5))
                            .lineSpacing(4)
                            .foregroundStyle(Color.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("— frankly")
                            .font(.display(12.5, .bold, relativeTo: .footnote))
                            .foregroundStyle(Color.muted)
                            .padding(.top, 2)
                    }
                } else if daily.failed {
                    // Say we couldn't read the numbers, never imply there were none.
                    RetryLine(message: "Couldn't reach the server to read today's numbers.") { await daily.load() }
                } else {
                    Text("Today's note is taking a moment — log something and check back.")
                        .font(.body(15))
                        .foregroundStyle(Color.muted)
                }
            }
        }
    }
}

struct MoodChip: View {
    let mood: Mood

    var body: some View {
        HStack(spacing: 7) {
            BreathingDot(color: mood.color)
            Text(mood.label.uppercased())
                .font(.body(11, .bold, relativeTo: .caption2))
                .tracking(1.1)
        }
        .foregroundStyle(mood.color)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .overlay(Capsule().strokeBorder(Color.line))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Today: \(mood.label)")
    }
}

private struct StreakChip: View {
    let days: Int
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "flame.fill").font(.system(size: 11)).foregroundStyle(color)
            Text("\(days)").font(.num(12, .bold)).foregroundStyle(color)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(Color.inset, in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(days)-day streak with Frankly")
    }
}

// MARK: - Hero

/// Safe to spend. With no income on file the figure is just negative spend, so it shows
/// what is actually known and asks for the missing number instead of printing a
/// confident 0,00 € (the `income_known` gate).
private struct HeroCard: View {
    let state: Loadable<InsightsSummaryOut>
    let timezone: String?
    let retry: () async -> Void
    @Environment(\.navigate) private var navigate

    var body: some View {
        let progress = CalendarDate.monthProgress(timezone)
        let monthName = CalendarDate.monthName(CalendarDate.currentMonth(timezone))

        Card(padding: .hv(24, 28)) {
            VStack(alignment: .leading, spacing: 0) {
                let safe = state.value?.safeToSpend
                Text(safe.map { $0.incomeKnown ? "Safe to spend" : "Spent this month" }?.uppercased() ?? "SAFE TO SPEND")
                    .font(.body(13, .semibold, relativeTo: .footnote))
                    .tracking(1.56)
                    .foregroundStyle(Color.muted)

                switch state {
                case .loaded(let summary) where !summary.safeToSpend.incomeKnown:
                    CountingHero(cents: summary.safeToSpend.spentCents).padding(.top, 8)
                    Text("That's everything you've logged in \(monthName). Tell Frankly your monthly income and it can work out what's actually safe to spend.")
                        .font(.body(14.5))
                        .lineSpacing(4)
                        .foregroundStyle(Color.ink2)
                        .padding(.top, 8)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Add your income") { navigate(.settings) }
                        .buttonStyle(.primary)
                        .padding(.top, 16)

                case .loaded(let summary):
                    let s = summary.safeToSpend
                    CountingHero(cents: s.safeToSpendCents).padding(.top, 8)
                    Subline(safe: s, monthName: monthName, daysLeft: progress.left)
                        .padding(.top, 6)
                    MonthPulse(day: progress.day, days: progress.days, monthName: monthName)
                        .padding(.top, 20)

                case .failed(let message):
                    RetryLine(message: message, retry: retry).padding(.top, 12)

                case .loading:
                    Text("Loading…").font(.body(15)).foregroundStyle(Color.muted).padding(.top, 12)
                }
            }
        }
    }
}

/// "for the rest of June · 12 days to go. That's about 30,00 € a day. 800,00 € of
/// repeating bills is already held back." The last clause explains a figure that would
/// otherwise drop by a month's rent with nothing to say why.
private struct Subline: View {
    let safe: SafeToSpendOut
    let monthName: String
    let daysLeft: Int
    @Environment(\.currency) private var currency

    var body: some View {
        let perDay = daysLeft > 0 ? (max(0, safe.safeToSpendCents) + Int64(daysLeft) / 2) / Int64(daysLeft) : 0
        var text = Text("for the rest of \(monthName) · ").foregroundColor(.ink2)
            + Text("\(daysLeft)").font(.num(14.5)).foregroundColor(.ink2)
            + Text(" days to go. ").foregroundColor(.ink2)
        if perDay > 0 {
            text = text + Text("That's about ").foregroundColor(.muted)
                + Text(Money.format(perDay, currency: currency)).font(.num(14.5)).foregroundColor(.muted)
                + Text(" a day. ").foregroundColor(.muted)
        }
        if safe.upcomingCents > 0 {
            text = text + Text(Money.format(safe.upcomingCents, currency: currency)).font(.num(14.5)).foregroundColor(.muted)
                + Text(" of repeating bills is already held back.").foregroundColor(.muted)
        }
        return text
            .font(.body(14.5))
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The month as a line: elapsed share filled, a tick at today.
private struct MonthPulse: View {
    let day: Int
    let days: Int
    let monthName: String

    var body: some View {
        let fraction = Double(day) / Double(max(days, 1))
        VStack(spacing: 7) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.inset).frame(height: 6)
                    Capsule()
                        .fill(LinearGradient(colors: [.line2, .ink2], startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * fraction, height: 6)
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color.ink)
                        .frame(width: 2, height: 12)
                        .offset(x: geo.size.width * fraction - 1)
                }
                .frame(height: 12)
            }
            .frame(height: 12)
            HStack {
                Text("\(monthName) 1")
                Spacer()
                Text("today")
                Spacer()
                Text("\(monthName) \(days)")
            }
            .font(.body(11.5))
            .foregroundStyle(Color.muted)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Day \(day) of \(days)")
    }
}

// MARK: - Recent and budgets

private struct RecentCard: View {
    let items: [TransactionOut]?
    let categories: [String: CategoryOut]
    let timezone: String?

    var body: some View {
        Card(padding: .zero) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Recent").font(.body(15, .semibold)).foregroundStyle(Color.ink)
                    Spacer()
                    Text("last few").font(.body(13)).foregroundStyle(Color.muted)
                }
                .padding(.horizontal, 22)
                .padding(.top, 20)
                .padding(.bottom, 4)

                VStack(spacing: 0) {
                    if let items, !items.isEmpty {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, t in
                            let category = t.categoryId.flatMap { categories[$0] }
                            let amount = Ledger.rowAmount(t)
                            HStack(spacing: 13) {
                                CategoryAvatar(initial: String(t.label.prefix(1)).uppercased(), category: category?.name, color: category?.color)
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 7) {
                                        Text(t.label).font(.body(14.5, .semibold)).foregroundStyle(Color.ink).lineLimit(1)
                                        if t.source == "nl_parse" { AiBadge() }
                                    }
                                    Text("\(category?.name ?? "Uncategorised") · \(CalendarDate.relativeDay(t.occurredOn, timezone: timezone))")
                                        .font(.body(12.5))
                                        .foregroundStyle(Color.muted)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 8)
                                MoneyText(
                                    cents: amount.cents,
                                    signed: amount.signed,
                                    tone: amount.tone == .go ? .go : amount.tone == .muted ? .muted : .default,
                                    size: 16
                                )
                            }
                            .padding(.vertical, 12)
                            if index < items.count - 1 { Hairline() }
                        }
                    } else if items != nil {
                        Text("No transactions yet this month.")
                            .font(.body(14))
                            .foregroundStyle(Color.muted)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                    } else {
                        RingSpinner().frame(maxWidth: .infinity).padding(.vertical, 24)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 8)
            }
        }
    }
}

private struct BudgetsGlance: View {
    let budgets: [BudgetActualOut]?
    @Environment(\.currency) private var currency

    var body: some View {
        Card(padding: .zero) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Budgets").font(.body(15, .semibold)).foregroundStyle(Color.ink)
                    Spacer()
                    if budgets?.contains(where: { !$0.onTrack }) == true {
                        Text("running hot").font(.body(12.5, .semibold)).foregroundStyle(Color.wait)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 20)
                .padding(.bottom, 14)

                VStack(alignment: .leading, spacing: 16) {
                    if let budgets, !budgets.isEmpty {
                        ForEach(budgets.prefix(4)) { b in
                            VStack(alignment: .leading, spacing: 7) {
                                HStack {
                                    HStack(spacing: 8) {
                                        Circle().fill(categoryColor(b.categoryName, b.color)).frame(width: 9, height: 9)
                                        Text(b.categoryName).font(.body(14, .semibold)).foregroundStyle(Color.ink).lineLimit(1)
                                    }
                                    Spacer()
                                    Text("\(Money.format(b.spentCents, currency: currency)) / \(Money.format(b.limitCents, currency: currency))")
                                        .font(.num(13))
                                        .foregroundStyle(Color.muted)
                                        .lineLimit(1)
                                }
                                BudgetBar(spentFraction: b.spentFraction, elapsedFraction: b.elapsedFraction, onTrack: b.onTrack)
                            }
                        }
                    } else if budgets != nil {
                        EmptyState(title: "No budgets yet", hint: "Set monthly limits on the Budgets tab.")
                    } else {
                        RingSpinner().frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 20)
            }
        }
    }
}

/// "AI" tag on entries parsed by Frankly.
struct AiBadge: View {
    var body: some View {
        Text("AI")
            .font(.body(9.5, .bold, relativeTo: .caption2))
            .tracking(0.76)
            .foregroundStyle(Color.go)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.line2))
            .accessibilityLabel("Parsed by Frankly")
    }
}

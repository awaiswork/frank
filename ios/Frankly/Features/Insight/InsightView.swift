import SwiftUI

/// Insight (`pages/Insight.tsx`): what the month did, where the money went, and what moved
/// against last month.
struct InsightView: View {
    let user: UserOut

    @Environment(LedgerEvents.self) private var ledger
    @Environment(\.currency) private var currency
    @State private var month = ""
    @State private var state: Loadable<InsightsSummaryOut> = .loading

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("YOUR MONTH").font(.body(12.5, .bold)).tracking(1.75).foregroundStyle(Color.muted)
                Spacer()
                if !month.isEmpty { MonthSwitcher(month: $month, size: 15) }
            }
            LoadableView(state: state, retry: load) { content($0) }
        }
        .pageScroll { await load() }
        .onAppear { if month.isEmpty { month = CalendarDate.currentMonth(user.timezone) } }
        .task(id: "\(month)|\(ledger.version)") {
            guard !month.isEmpty else { return }
            await load()
        }
    }

    private func load() async {
        do { state = .loaded(try await API.insights(month: month)) } catch { state = .failed(error.displayMessage) }
    }

    @ViewBuilder
    private func content(_ s: InsightsSummaryOut) -> some View {
        let spend = s.spendByCategory.filter { $0.spentCents > 0 }
        let thisTotal = spend.reduce(Int64(0)) { $0 + $1.spentCents }
        let prevTotal = s.monthOverMonth.reduce(Int64(0)) { $0 + $1.prevMonthCents }
        let delta = thisTotal - prevTotal
        let movers = s.monthOverMonth.filter { $0.deltaCents != 0 }.sorted { abs($0.deltaCents) > abs($1.deltaCents) }
        let topIncrease = movers.first { $0.deltaCents > 0 }

        let headline = thisTotal == 0 ? "Nothing logged yet this month."
            : prevTotal == 0 ? "Your first month with Frankly."
            : delta < 0 ? "A lighter month than last."
            : delta > 0 ? "Spending's up this month."
            : "Holding steady with last month."

        Text(headline)
            .font(.display(30, relativeTo: .largeTitle))
            .tracking(-0.6)
            .foregroundStyle(Color.ink)
            .fixedSize(horizontal: false, vertical: true)

        MonthLedger(totals: s.totals)

        if thisTotal == 0 {
            EmptyState(title: "No spending to analyse", hint: "Log a few transactions and check back.")
        } else {
            summary(thisTotal: thisTotal, prevTotal: prevTotal, delta: delta, top: topIncrease)

            Card {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Where it went").font(.body(14, .semibold)).foregroundStyle(Color.ink)
                    // At phone width the web's legend wraps below the donut (its basis
                    // is 200px), so it sits underneath here too, one row per category.
                    Donut(slices: spend.map { (categoryColor($0.categoryName, $0.color), $0.spentCents) }, total: thisTotal)
                        .frame(width: 132, height: 132)
                    VStack(spacing: 11) {
                        ForEach(Array(spend.enumerated()), id: \.offset) { _, c in
                            HStack(spacing: 10) {
                                Circle().fill(categoryColor(c.categoryName, c.color)).frame(width: 9, height: 9)
                                Text(c.categoryName ?? "Uncategorised").font(.body(13.5)).foregroundStyle(Color.ink2).lineLimit(1)
                                Spacer(minLength: 4)
                                Text("\((c.spentCents * 100 + thisTotal / 2) / thisTotal)%").font(.num(13.5)).foregroundStyle(Color.muted)
                                Text(Money.format(c.spentCents, currency: currency))
                                    .font(.num(13.5, .bold)).foregroundStyle(Color.ink)
                                    .lineLimit(1).frame(minWidth: 72, alignment: .trailing)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }

            if !movers.isEmpty {
                let maxAbs = Double(abs(movers[0].deltaCents))
                Card {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("What changed vs last month").font(.body(14, .semibold)).foregroundStyle(Color.ink)
                        ForEach(Array(movers.prefix(5).enumerated()), id: \.offset) { _, m in
                            let up = m.deltaCents > 0
                            HStack(spacing: 14) {
                                Text(m.categoryName ?? "Uncategorised").font(.body(13.5)).foregroundStyle(Color.ink)
                                    .lineLimit(1).frame(width: 96, alignment: .leading)
                                ProgressTrack(fraction: Double(abs(m.deltaCents)) / maxAbs, color: up ? .over : .go)
                                Text(Money.format(m.deltaCents, currency: currency, signed: true))
                                    .font(.num(13.5, .bold)).foregroundStyle(up ? Color.over : Color.go)
                                    .lineLimit(1).frame(minWidth: 72, alignment: .trailing)
                            }
                        }
                    }
                }
            }

            if let top = topIncrease {
                FranklyCallout {
                    Text("If you want one thing to act on: keep an eye on \(top.categoryName ?? "that category") next month — it's where the creep is.")
                }
            }
        }
    }

    private func summary(thisTotal: Int64, prevTotal: Int64, delta: Int64, top: CategoryMoMOut?) -> some View {
        var t = Text("You've spent ") + Text(Money.format(thisTotal, currency: currency)).font(.num(16, .bold)).foregroundColor(.ink) + Text(" this month")
        if prevTotal > 0 {
            t = t + Text(" — ")
                + Text(Money.format(abs(delta), currency: currency)).font(.num(16, .bold)).foregroundColor(delta <= 0 ? .go : .over)
                + Text(delta <= 0 ? " less than last month" : " more than last month")
        }
        t = t + Text(". ")
        if let top {
            t = t + Text("The line to watch is \(top.categoryName ?? "uncategorised"): up ")
                + Text(Money.format(top.deltaCents, currency: currency)).font(.num(16, .bold)).foregroundColor(.over) + Text(".")
        }
        return t.font(.body(16)).lineSpacing(4).foregroundStyle(Color.ink2).fixedSize(horizontal: false, vertical: true)
    }
}

/// A ring of slices, each its share of the month (presentation only).
private struct Donut: View {
    let slices: [(color: Color, cents: Int64)]
    let total: Int64

    var body: some View {
        ZStack {
            ForEach(Array(slices.enumerated()), id: \.offset) { i, s in
                let start = slices.prefix(i).reduce(0.0) { $0 + Double($1.cents) } / Double(max(total, 1))
                let end = start + Double(s.cents) / Double(max(total, 1))
                Circle()
                    .trim(from: start, to: end)
                    .stroke(s.color, style: StrokeStyle(lineWidth: 16))
                    .rotationEffect(.degrees(-90))
            }
        }
        .padding(8)
        .accessibilityHidden(true)
    }
}

/// What the month actually did: in, out, and the difference. Not a forecast (that is
/// safe-to-spend); transfers and corrections are outside both figures.
private struct MonthLedger: View {
    let totals: MonthTotalsOut

    var body: some View {
        if totals.entryCount > 0 {
            let up = totals.netCents > 0
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .bottom) {
                        figure("Came in", totals.incomeCents, .go)
                        Spacer()
                        figure("Went out", totals.spentCents, .default)
                        Spacer()
                        figure(totals.netCents == 0 ? "Level" : up ? "Kept" : "Short by", abs(totals.netCents),
                               totals.netCents == 0 ? .muted : up ? .go : .over, trailing: true)
                    }
                    (Text("What this month actually did, from ") + Text("\(totals.entryCount)").font(.num(12))
                     + Text(totals.entryCount == 1 ? " entry" : " entries")
                     + Text(" — not a forecast. Money moved between your own accounts isn't counted either way."))
                        .font(.body(12)).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func figure(_ label: String, _ cents: Int64, _ tone: MoneyText.Tone, trailing: Bool = false) -> some View {
        VStack(alignment: trailing ? .trailing : .leading, spacing: 2) {
            Text(label).font(.body(12.5)).foregroundStyle(Color.muted)
            MoneyText(cents: cents, tone: tone, size: 19)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }
}

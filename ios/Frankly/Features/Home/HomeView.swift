import SwiftUI

struct HomeView: View {
    let user: UserOut
    @Environment(LedgerEvents.self) private var ledger
    @State private var data: Loadable<(DailyNoteOut, InsightsSummaryOut)> = .loading

    var body: some View {
        Group {
            switch data {
            case .loading:
                WakingUpProgress().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                ErrorStateView(message: message) { await load() }
            case .loaded(let (daily, summary)):
                content(daily: daily, summary: summary)
            }
        }
        .navigationTitle("Today")
        .toolbar { ToolbarItem(placement: .primaryAction) { AddEntryButton() } }
        .task(id: ledger.version) { await load() }
    }

    private func content(daily: DailyNoteOut, summary: InsightsSummaryOut) -> some View {
        List {
            Section {
                DailyNoteCard(note: daily)
            }

            Section {
                HeroCard(safe: summary.safeToSpend, currency: user.currency, month: summary.month)
            }

            Section("This month") {
                amountRow("Money in", summary.totals.incomeCents)
                amountRow("Money out", summary.totals.spentCents)
                amountRow("Difference", summary.totals.netCents, signed: true)
            }

            let top = summary.spendByCategory.filter { $0.spentCents > 0 }.prefix(5)
            if !top.isEmpty {
                Section("Where it went") {
                    ForEach(Array(top.enumerated()), id: \.offset) { _, row in
                        HStack {
                            Circle().fill(Color(hex: row.color)).frame(width: 10, height: 10)
                            Text(row.categoryName ?? "Uncategorised")
                            Spacer()
                            Text(Money.format(row.spentCents, currency: user.currency))
                                .monospacedDigit()
                        }
                    }
                }
            }
        }
        .refreshable { await load() }
    }

    private func amountRow(_ label: String, _ cents: Int64, signed: Bool = false) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(Money.format(cents, currency: user.currency, signed: signed))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
    }

    private func load() async {
        do {
            async let daily: DailyNoteOut = APIClient.shared.get("advisor/daily")
            async let summary: InsightsSummaryOut = APIClient.shared.get("insights/summary")
            data = .loaded(try await (daily, summary))
        } catch is CancellationError {
            return
        } catch {
            // Deliberately not keeping the previous figures on screen: an old balance
            // shown as current is the one thing this app must not do.
            data = .failed(error.displayMessage)
        }
    }
}

/// The server's note for today. The mood is the server's too; nothing here derives one.
private struct DailyNoteCard: View {
    let note: DailyNoteOut

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(note.mood.label)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(note.mood.color.opacity(0.18), in: Capsule())
                    .foregroundStyle(note.mood.color)
                Spacer()
                if note.streak > 1 {
                    Label("\(note.streak) days", systemImage: "flame")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Text(note.headline).font(.headline)
            Text(note.note).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

/// Safe-to-spend, but only when it means something. With no income on file the figure
/// is just negative spending, so we show what we know and ask for what we don't.
private struct HeroCard: View {
    let safe: SafeToSpendOut
    let currency: String
    let month: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if safe.incomeKnown {
                Text("SAFE TO SPEND")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                let parts = Money.parts(safe.safeToSpendCents, currency: currency)
                Text(Money.format(safe.safeToSpendCents, currency: currency))
                    .font(.system(size: 44, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .foregroundStyle(parts.negative ? .red : .primary)
                Text("for the rest of \(monthName).")
                    .foregroundStyle(.secondary)
                if safe.upcomingCents > 0 {
                    Text("\(Money.format(safe.upcomingCents, currency: currency)) of repeating bills is already held back.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("SPENT THIS MONTH")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(Money.format(safe.spentCents, currency: currency))
                    .font(.system(size: 44, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                Text("Add your monthly income in Settings and Frankly can tell you what's safe to spend.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }

    /// "December", from the server's `YYYY-MM`.
    private var monthName: String {
        let parts = month.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2, (1...12).contains(parts[1]) else { return "the month" }
        return Calendar(identifier: .gregorian).standaloneMonthSymbols[parts[1] - 1]
    }
}

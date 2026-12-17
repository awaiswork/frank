import SwiftUI

struct TransactionsView: View {
    let user: UserOut
    @Environment(LedgerEvents.self) private var ledger
    @Environment(\.openCapture) private var openCapture

    @State private var state: Loadable<Void> = .loading
    @State private var items: [TransactionOut] = []
    @State private var total = 0
    @State private var page = 1
    @State private var hasMore = false
    @State private var loadingMore = false
    @State private var categories: [String: CategoryOut] = [:]
    @State private var actionError: String?

    var body: some View {
        Group {
            switch state {
            case .loading:
                WakingUpProgress().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                ErrorStateView(message: message) { await reload() }
            case .loaded:
                if items.isEmpty {
                    ContentUnavailableView {
                        Label("No entries yet", systemImage: "tray")
                    } description: {
                        Text("Log what you spend and earn, and Frankly does the arithmetic.")
                    } actions: {
                        Button("Add an entry") { openCapture(.new) }
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    list
                }
            }
        }
        .navigationTitle("Entries")
        .toolbar { ToolbarItem(placement: .primaryAction) { AddEntryButton() } }
        .task(id: ledger.version) { await reload() }
        .errorAlert($actionError)
    }

    private var list: some View {
        List {
            ForEach(groups, id: \.date) { group in
                Section(CalendarDate.heading(for: group.date, timezone: user.timezone)) {
                    ForEach(group.items) { tx in
                        TransactionRow(tx: tx, category: tx.categoryId.flatMap { categories[$0] }, user: user)
                            .contentShape(Rectangle())
                            .onTapGesture { if tx.isEditableHere { openCapture(.edit(tx)) } }
                            .swipeActions {
                                Button("Delete", role: .destructive) {
                                    Task { await delete(tx) }
                                }
                            }
                    }
                }
            }

            Section {
                if hasMore {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                    .task { await loadMore() }
                } else {
                    // `total` is counted by the server over the same filters as the list.
                    Text(total == 1 ? "1 entry" : "\(total) entries")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .listRowBackground(Color.clear)
        }
        .refreshable { await reload() }
    }

    private var groups: [(date: String, items: [TransactionOut])] {
        var order: [String] = []
        var byDate: [String: [TransactionOut]] = [:]
        for tx in items {
            if byDate[tx.occurredOn] == nil { order.append(tx.occurredOn) }
            byDate[tx.occurredOn, default: []].append(tx)
        }
        return order.map { ($0, byDate[$0] ?? []) }
    }

    private func reload() async {
        do {
            async let firstPage: TransactionsPage = APIClient.shared.get("transactions", query: ["page": "1"])
            async let cats: [CategoryOut] = APIClient.shared.get("categories")
            let (p, c) = try await (firstPage, cats)
            categories = Dictionary(uniqueKeysWithValues: c.map { ($0.id, $0) })
            items = p.items
            total = p.total
            page = 1
            hasMore = p.hasMore
            state = .loaded(())
        } catch is CancellationError {
            return
        } catch {
            state = .failed(error.displayMessage)
        }
    }

    private func loadMore() async {
        guard hasMore, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        do {
            let next: TransactionsPage = try await APIClient.shared.get(
                "transactions", query: ["page": String(page + 1)]
            )
            let known = Set(items.map(\.id))
            items += next.items.filter { !known.contains($0.id) }
            page = next.page
            total = next.total
            hasMore = next.hasMore
        } catch {
            hasMore = false
            actionError = error.displayMessage
        }
    }

    private func delete(_ tx: TransactionOut) async {
        do {
            try await APIClient.shared.delete("transactions/\(tx.id)")
            ledger.changed()
        } catch {
            actionError = error.displayMessage
        }
    }
}

private struct TransactionRow: View {
    let tx: TransactionOut
    let category: CategoryOut?
    let user: UserOut

    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(Color(hex: category?.color))
                .frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(tx.description).lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(amount)
                    .monospacedDigit()
                    .foregroundStyle(tx.direction > 0 ? .green : .primary)
                if tx.currency.uppercased() != user.currency.uppercased() {
                    Text(Money.formatForeign(tx.amountCents, currency: tx.currency, base: user.currency))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var subtitle: String {
        if let name = category?.name { return name }
        switch tx.kind {
        case "transfer": return "Transfer"
        case "refund": return "Refund"
        case "adjustment_up", "adjustment_down": return "Balance correction"
        default: return "Uncategorised"
        }
    }

    /// Reports and lists read `base_amount_cents`: what it came to in your own currency.
    private var amount: String {
        switch tx.direction {
        case 0: Money.format(tx.baseAmountCents, currency: user.currency)
        case let d: Money.format(Int64(d) * tx.baseAmountCents, currency: user.currency, signed: true)
        }
    }
}

extension TransactionOut {
    /// +1 money in, −1 money out, 0 for a transfer (it only moves between your accounts).
    /// An exhaustive switch over every kind the server allows: a new kind lands in the
    /// `default` branch and shows unsigned rather than being guessed into a direction.
    var direction: Int {
        switch kind {
        case "income", "refund", "adjustment_up": 1
        case "expense", "adjustment_down": -1
        default: 0
        }
    }

    /// The MVP edits only what it can create. Transfers, refunds and corrections
    /// carry rules (counter accounts, treatment) this app does not model yet.
    var isEditableHere: Bool { kind == "expense" || kind == "income" }
}

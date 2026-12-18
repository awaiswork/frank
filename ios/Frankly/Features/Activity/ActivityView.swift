import SwiftUI

/// Activity (`pages/Transactions.tsx`): a month of entries, searchable and filterable by
/// category, grouped by day with each day's net. Says how many it is showing of how many
/// exist, because a list that stops short must not read as a finished month.
struct ActivityView: View {
    let user: UserOut

    @Environment(LedgerEvents.self) private var ledger
    @Environment(\.openCapture) private var openCapture
    @Environment(\.currency) private var currency

    @State private var month = ""
    @State private var query = ""
    @State private var categoryId: String?
    @State private var categories: [CategoryOut] = []
    @State private var accountNames: [String: String] = [:]
    @State private var loaded: [TransactionOut] = []
    @State private var total = 0
    @State private var page = 1
    @State private var hasMore = false
    @State private var state: Loadable<Void> = .loading
    @State private var loadingMore = false
    @State private var error: String?

    private var catById: [String: CategoryOut] { Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0) }) }

    private var groups: [(day: String, items: [TransactionOut])] {
        Dictionary(grouping: loaded, by: \.occurredOn)
            .map { ($0.key, $0.value) }
            .sorted { $0.day > $1.day }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            chips
            content
        }
        .pageScroll { await reload() }
        .onAppear { if month.isEmpty { month = CalendarDate.currentMonth(user.timezone) } }
        .task(id: "\(month)|\(categoryId ?? "")|\(ledger.version)|\(query)") {
            guard !month.isEmpty else { return }
            // Debounce typing; filter and month changes land after the same short pause.
            try? await Task.sleep(for: .milliseconds(250))
            if Task.isCancelled { return }
            await reload()
        }
        .task {
            categories = (try? await API.categories()) ?? []
            let accounts = (try? await API.accounts(includeArchived: true))?.accounts ?? []
            accountNames = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0.name) })
        }
        .errorAlert($error)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                arrow("chevron.left", "Previous month") { month = CalendarDate.shiftMonth(month, -1) }
                Text(CalendarDate.monthLabel(month))
                    .font(.display(22))
                    .tracking(-0.44)
                    .foregroundStyle(Color.ink)
                    .lineLimit(1)
                arrow("chevron.right", "Next month") { month = CalendarDate.shiftMonth(month, 1) }
            }
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .medium)).foregroundStyle(Color.muted)
                TextField("", text: $query, prompt: Text("Search").foregroundStyle(Color.faint))
                    .font(.body(14))
                    .foregroundStyle(Color.ink)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Color.faint)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(Color.surface, in: RoundedRectangle(cornerRadius: Radius.input, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.input, style: .continuous).strokeBorder(Color.line2))
        }
    }

    private func arrow(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.ink2)
                .frame(width: 34, height: 34)
                .background(Color.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.line2))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var chips: some View {
        FlowLayout(spacing: 8) {
            Chip(label: "All", active: categoryId == nil) { categoryId = nil }
            ForEach(categories.filter { $0.kind == .expense }) { c in
                Chip(label: c.name, active: categoryId == c.id) { categoryId = c.id }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .loading where loaded.isEmpty:
            WakingUpProgress().frame(maxWidth: .infinity).padding(.vertical, 40)
        case .failed(let message) where loaded.isEmpty:
            ErrorStateView(message: message) { await reload() }
        default:
            if groups.isEmpty {
                Card(padding: .hv(24, 48)) {
                    VStack(spacing: 4) {
                        Text("Nothing here").font(.body(16, .semibold)).foregroundStyle(Color.ink)
                        Text(query.isEmpty && categoryId == nil ? "Nothing logged this month yet." : "No transactions match that.")
                            .font(.body(14)).foregroundStyle(Color.muted)
                        if query.isEmpty && categoryId == nil {
                            Button("Log your first one") { openCapture() }
                                .buttonStyle(.primary)
                                .padding(.top, 16)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(groups, id: \.day) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(CalendarDate.heading(for: group.day, timezone: user.timezone).uppercased())
                                    .font(.body(12.5, .bold, relativeTo: .caption))
                                    .tracking(0.75)
                                    .foregroundStyle(Color.muted)
                                Spacer()
                                Text(Money.format(Ledger.dayNet(group.items), currency: currency, signed: true))
                                    .font(.num(12.5, .semibold))
                                    .foregroundStyle(Color.muted)
                            }
                            .padding(.horizontal, 2)
                            Card(padding: .zero) {
                                VStack(spacing: 0) {
                                    ForEach(Array(group.items.enumerated()), id: \.element.id) { index, tx in
                                        row(tx)
                                        if index < group.items.count - 1 { Hairline() }
                                    }
                                }
                            }
                        }
                    }
                    footer
                }
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 12) {
            (Text("Showing ") + Text("\(loaded.count)").font(.num(13)) + Text(" of ")
             + Text("\(total)").font(.num(13)) + Text(total == 1 ? " entry" : " entries")
             + Text(" in \(CalendarDate.monthLabel(month))."))
                .font(.body(13))
                .foregroundStyle(Color.muted)
            if hasMore {
                Button(loadingMore ? "Loading…" : "Show more") { Task { await loadMore() } }
                    .buttonStyle(.secondary)
                    .disabled(loadingMore)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }

    private func row(_ tx: TransactionOut) -> some View {
        let category = tx.categoryId.flatMap { catById[$0] }
        let amount = Ledger.rowAmount(tx)
        let editable = tx.kind == .expense || tx.kind == .income
        return Button {
            if editable { openCapture(.edit(tx)) }
        } label: {
            HStack(spacing: 13) {
                CategoryAvatar(initial: String(tx.label.prefix(1)).uppercased(), category: category?.name, color: category?.color, size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 7) {
                        Text(tx.label).font(.body(14.5, .semibold)).foregroundStyle(Color.ink).lineLimit(1)
                        if tx.source == "nl_parse" { AiBadge() }
                    }
                    subtitle(tx, category: category)
                        .font(.body(12.5))
                        .foregroundStyle(Color.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                MoneyText(cents: amount.cents, signed: amount.signed,
                          tone: amount.tone == .go ? .go : amount.tone == .muted ? .muted : .default, size: 15.5)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if editable {
                Button { openCapture(.edit(tx)) } label: { Label("Edit", systemImage: "pencil") }
            }
            // You refund *a purchase*, so this opens on that purchase.
            if tx.kind == .expense {
                Button {
                    openCapture(.new(CapturePrefill(kind: .refund, amountCents: tx.amountCents, categoryId: tx.categoryId,
                                                    accountId: tx.accountId, description: tx.label)))
                } label: { Label("Refund this", systemImage: "arrow.uturn.backward") }
            }
            Button(role: .destructive) {
                Task { await delete(tx) }
            } label: { Label("Delete", systemImage: "trash") }
        }
    }

    /// For a transfer the two accounts are the information. A foreign amount leads, since
    /// it is what makes the row worth a second look; a category is guessable from the name.
    private func subtitle(_ tx: TransactionOut, category: CategoryOut?) -> Text {
        let from = tx.accountId.flatMap { accountNames[$0] }
        let to = tx.counterAccountId.flatMap { accountNames[$0] }
        let base: String
        switch tx.kind {
        case .transfer: base = from != nil && to != nil ? "\(from!) → \(to!)" : "Moved between accounts"
        case .adjustmentUp, .adjustmentDown: base = "Balance correction" + (from.map { " · \($0)" } ?? "")
        case .refund: base = "Refunded" + (category.map { " · \($0.name)" } ?? "")
        default: base = category?.name ?? "Uncategorised"
        }
        if tx.currency.uppercased() != currency.uppercased() || tx.baseAmountCents != tx.amountCents {
            let foreign = Money.formatForeign(tx.amountCents, currency: tx.currency, base: currency)
            return Text(foreign).foregroundColor(.ink2) + Text(category.map { " · \($0.name)" } ?? "")
        }
        return Text(base)
    }

    // MARK: Data

    private func reload() async {
        do {
            let p = try await API.transactions(month: month, q: query.trimmingCharacters(in: .whitespaces), categoryId: categoryId)
            loaded = p.items
            total = p.total
            page = 1
            hasMore = p.hasMore
            state = .loaded(())
        } catch {
            state = .failed(error.displayMessage)
        }
    }

    private func loadMore() async {
        loadingMore = true
        defer { loadingMore = false }
        do {
            let p = try await API.transactions(month: month, q: query.trimmingCharacters(in: .whitespaces), categoryId: categoryId, page: page + 1)
            loaded += p.items.filter { new in !loaded.contains { $0.id == new.id } }
            total = p.total
            page += 1
            hasMore = p.hasMore
        } catch {
            self.error = error.displayMessage
        }
    }

    private func delete(_ tx: TransactionOut) async {
        do {
            try await API.deleteTransaction(tx.id)
            ledger.changed()
        } catch {
            self.error = error.displayMessage
        }
    }
}

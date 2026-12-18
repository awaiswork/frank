import SwiftUI

/// Budgets (`pages/Budgets.tsx`): a limit per expense category, with spending against it
/// and a mark for today's pace. Limits carry forward, so a new month starts with last
/// month's until it is given its own.
struct BudgetsView: View {
    let user: UserOut

    @Environment(LedgerEvents.self) private var ledger
    @Environment(\.currency) private var currency

    @State private var month = ""
    @State private var categories: [CategoryOut]?
    @State private var budgets: [BudgetActualOut] = []
    @State private var failed: String?

    private var expenseCats: [CategoryOut] { (categories ?? []).filter { $0.kind == .expense } }
    private var byCategory: [String: BudgetActualOut] { Dictionary(uniqueKeysWithValues: budgets.map { ($0.categoryId, $0) }) }

    var body: some View {
        let totalSpent = budgets.reduce(Int64(0)) { $0 + $1.spentCents }
        let totalLimit = budgets.reduce(Int64(0)) { $0 + $1.limitCents }
        let daysLeft = CalendarDate.monthProgress(user.timezone).left

        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Text("Budgets").font(.display(22)).tracking(-0.44).foregroundStyle(Color.ink)
                    Spacer(minLength: 0)
                    if !month.isEmpty { MonthSwitcher(month: $month, size: 15) }
                }
                Text("The mark shows today's pace. Past it means you're spending ahead of the month.")
                    .font(.body(14))
                    .foregroundStyle(Color.muted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(Money.format(totalSpent, currency: currency, symbol: false))
                        .font(.num(20, .semibold)).foregroundStyle(Color.ink)
                    Text("/ \(Money.format(totalLimit, currency: currency))")
                        .font(.num(15)).foregroundStyle(Color.muted)
                    Spacer()
                    Text("spent of budgeted · \(daysLeft) days left")
                        .font(.body(12.5)).foregroundStyle(Color.muted)
                }
            }

            if let failed {
                ErrorStateView(message: failed) { await load() }
            } else if categories == nil {
                Text("Loading categories…").font(.body(14)).foregroundStyle(Color.muted)
            } else {
                VStack(spacing: 12) {
                    ForEach(expenseCats) { c in
                        BudgetRow(category: c, budget: byCategory[c.id], month: month, daysLeft: daysLeft) {
                            ledger.changed()
                        }
                        .id("\(c.id)|\(month)")
                    }
                }
            }
        }
        .pageScroll { await load() }
        .onAppear { if month.isEmpty { month = CalendarDate.currentMonth(user.timezone) } }
        .task(id: "\(month)|\(ledger.version)") {
            guard !month.isEmpty else { return }
            await load()
        }
    }

    private func load() async {
        do {
            async let c = API.categories()
            async let b = API.budgets(month: month)
            categories = try await c
            budgets = try await b
            failed = nil
        } catch {
            if categories == nil { failed = error.displayMessage }
        }
    }
}

private struct BudgetRow: View {
    let category: CategoryOut
    let budget: BudgetActualOut?
    let month: String
    let daysLeft: Int
    let changed: () -> Void

    @Environment(\.currency) private var currency
    @State private var editing = false
    @State private var value = ""
    @State private var busy = false
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        let over = budget.map { $0.spentCents > $0.limitCents } ?? false
        Card(padding: EdgeInsets(top: 17, leading: 19, bottom: 17, trailing: 19), border: over ? .over : .line) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    HStack(spacing: 10) {
                        Circle().fill(categoryColor(category.name, category.color)).frame(width: 10, height: 10)
                        Text(category.name).font(.body(15, .semibold)).foregroundStyle(Color.ink).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if editing || budget == nil {
                        editor
                    } else if let budget {
                        Button { start() } label: {
                            Text("\(Money.format(budget.spentCents, currency: currency, symbol: false)) / \(Money.format(budget.limitCents, currency: currency))")
                                .font(.num(14, .semibold))
                                .foregroundStyle(Color.muted)
                                .padding(.bottom, 1)
                                .overlay(alignment: .bottom) {
                                    Line().stroke(Color.line2, style: StrokeStyle(lineWidth: 1, dash: [3, 2])).frame(height: 1)
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Edit the limit")
                    }
                }
                .padding(.bottom, budget == nil ? 0 : 10)

                if let budget {
                    BudgetBar(spentFraction: budget.spentFraction, elapsedFraction: budget.elapsedFraction, onTrack: budget.onTrack)
                    note(budget, over: over).padding(.top, 8)
                    if over {
                        FranklyCallout(tone: .over) {
                            HStack(spacing: 0) {
                                Text("You've crossed the line — \(daysLeft) days to go. ")
                                Button("Nudge the limit?") { start() }
                                    .font(.body(13, .semibold))
                                    .underline()
                                    .buttonStyle(.plain)
                            }
                        }
                        .padding(.top, 10)
                    }
                }
                ErrorText(message: error).padding(.top, error == nil ? 0 : 8)
            }
        }
    }

    private var editor: some View {
        HStack(spacing: 8) {
            if let budget {
                Text("\(Money.format(budget.spentCents, currency: currency, symbol: false)) /")
                    .font(.num(14)).foregroundStyle(Color.muted).lineLimit(1)
            }
            TextField("", text: $value, prompt: Text("Limit").foregroundStyle(Color.faint))
                .keyboardType(.decimalPad)
                .focused($focused)
                .frame(width: 84)
                .fieldBox(height: 36, numeric: true, fontSize: 14)
                .accessibilityLabel("\(category.name) monthly limit")
            Button(budget == nil ? "Set" : "Save") { Task { await save() } }
                .buttonStyle(FranklyButtonStyle(variant: .secondary, height: 36, fontSize: 13))
                .disabled(busy)
            // Only when there is a limit to remove: limits carry forward, so without this
            // one set once would follow you for good.
            if budget != nil {
                Button("Remove") { Task { await remove() } }
                    .buttonStyle(FranklyButtonStyle(variant: .ghost, height: 36, fontSize: 13))
                    .disabled(busy)
            }
        }
    }

    private func note(_ b: BudgetActualOut, over: Bool) -> some View {
        let left = b.limitCents - b.spentCents
        let (text, color): (String, Color) = over
            ? ("Over by \(Money.format(b.spentCents - b.limitCents, currency: currency))", .over)
            : !b.onTrack
                ? ("\(Money.format(left, currency: currency)) left · ahead of pace", .wait)
                : ("\(Money.format(left, currency: currency)) left · on pace", .muted)
        return Text(text).font(.body(12.5, .semibold)).foregroundStyle(color)
    }

    private func start() {
        value = budget.map { Ledger.inputString($0.limitCents, currency: currency) } ?? ""
        editing = true
        focused = true
    }

    private func save() async {
        guard let cents = Money.parseCents(value, currency: currency), cents > 0 else {
            error = "Enter a limit, like 250."
            return
        }
        busy = true
        defer { busy = false }
        do {
            try await API.setBudget(categoryId: category.id, month: month, limitCents: cents)
            error = nil
            editing = false
            changed()
        } catch {
            self.error = error.displayMessage
        }
    }

    private func remove() async {
        busy = true
        defer { busy = false }
        do {
            try await API.removeBudget(categoryId: category.id, month: month)
            error = nil
            editing = false
            value = ""
            changed()
        } catch {
            self.error = error.displayMessage
        }
    }
}

private struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.minX, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
    }
}

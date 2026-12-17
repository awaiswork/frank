import SwiftUI

/// This month's budgets against what has been spent. Limits carry forward from the
/// last month that set any (the server's rule), so a new month is never empty.
struct BudgetsView: View {
    let user: UserOut
    @Environment(LedgerEvents.self) private var ledger

    @State private var state: Loadable<[BudgetActualOut]> = .loading
    @State private var categories: [CategoryOut] = []
    @State private var editor: BudgetEditorTarget?
    @State private var actionError: String?

    var body: some View {
        Group {
            switch state {
            case .loading:
                WakingUpProgress().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                ErrorStateView(message: message) { await load() }
            case .loaded(let budgets):
                if budgets.isEmpty {
                    ContentUnavailableView {
                        Label("No budgets yet", systemImage: "chart.bar")
                    } description: {
                        Text("Set a monthly limit for a category and Frankly tracks it as you spend.")
                    } actions: {
                        Button("Set a budget") { editor = .new }
                            .buttonStyle(.borderedProminent)
                            .disabled(unbudgeted(budgets).isEmpty)
                    }
                } else {
                    list(budgets)
                }
            }
        }
        .navigationTitle("Budgets")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    editor = .new
                } label: {
                    Label("Set a budget", systemImage: "plus")
                }
                .disabled(categories.isEmpty)
            }
        }
        .task(id: ledger.version) { await load() }
        .sheet(item: $editor) { target in
            BudgetEditor(
                user: user,
                target: target,
                choices: unbudgeted(loadedBudgets)
            ) { ledger.changed() }
        }
        .errorAlert($actionError)
    }

    private var loadedBudgets: [BudgetActualOut] {
        if case .loaded(let b) = state { return b }
        return []
    }

    private func unbudgeted(_ budgets: [BudgetActualOut]) -> [CategoryOut] {
        let taken = Set(budgets.map(\.categoryId))
        return categories.filter { $0.kind == "expense" && !taken.contains($0.id) }
    }

    private func list(_ budgets: [BudgetActualOut]) -> some View {
        List {
            Section {
                ForEach(budgets) { budget in
                    BudgetRow(budget: budget, currency: user.currency)
                        .contentShape(Rectangle())
                        .onTapGesture { editor = .existing(budget) }
                        .swipeActions {
                            Button("Remove", role: .destructive) {
                                Task { await remove(budget) }
                            }
                        }
                }
            } footer: {
                Text("Limits carry into next month until you change them.")
            }
        }
        .refreshable { await load() }
    }

    private func load() async {
        do {
            async let budgets: [BudgetActualOut] = APIClient.shared.get("budgets")
            async let cats: [CategoryOut] = APIClient.shared.get("categories")
            let (b, c) = try await (budgets, cats)
            categories = c
            state = .loaded(b)
        } catch is CancellationError {
            return
        } catch {
            state = .failed(error.displayMessage)
        }
    }

    private func remove(_ budget: BudgetActualOut) async {
        do {
            try await APIClient.shared.delete("budgets/\(budget.categoryId)")
            ledger.changed()
        } catch {
            actionError = error.displayMessage
        }
    }
}

private struct BudgetRow: View {
    let budget: BudgetActualOut
    let currency: String

    private var over: Bool { budget.spentCents > budget.limitCents }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Circle().fill(Color(hex: budget.color)).frame(width: 10, height: 10)
                Text(budget.categoryName)
                Spacer()
                // "300,00 / 400,00 €": the mark once, on the right-hand figure.
                Text("\(Money.format(budget.spentCents, currency: currency, symbol: false)) / \(Money.format(budget.limitCents, currency: currency))")
                    .monospacedDigit()
                    .font(.subheadline)
                    .foregroundStyle(over ? .red : .secondary)
            }
            ProgressView(value: min(max(budget.spentFraction, 0), 1))
                .tint(over ? .red : (budget.onTrack ? .green : .orange))
            if over {
                Text("\(Money.format(budget.spentCents - budget.limitCents, currency: currency)) over")
                    .font(.caption)
                    .foregroundStyle(.red)
            } else if !budget.onTrack {
                Text("Spending faster than the month is passing.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

enum BudgetEditorTarget: Identifiable {
    case new
    case existing(BudgetActualOut)

    var id: String {
        switch self {
        case .new: "new"
        case .existing(let b): b.categoryId
        }
    }
}

private struct BudgetEditor: View {
    let user: UserOut
    let target: BudgetEditorTarget
    let choices: [CategoryOut]
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var categoryId: String?
    @State private var limitText = ""
    @State private var busy = false
    @State private var error: String?

    private var limitCents: Int64? { Money.parseCents(limitText, currency: user.currency) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    switch target {
                    case .existing(let budget):
                        LabeledContent("Category", value: budget.categoryName)
                    case .new:
                        Picker("Category", selection: $categoryId) {
                            Text("Choose…").tag(String?.none)
                            ForEach(choices) { Text($0.name).tag(Optional($0.id)) }
                        }
                    }
                    HStack {
                        Text("Monthly limit")
                        Spacer()
                        TextField("0,00", text: $limitText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                        Text(Money.mark(for: user.currency)).foregroundStyle(.secondary)
                    }
                } footer: {
                    ErrorText(message: error)
                }
            }
            .navigationTitle("Budget")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(busy || limitCents == nil || categoryId == nil)
                }
            }
            .onAppear {
                if case .existing(let b) = target {
                    categoryId = b.categoryId
                    limitText = Money.format(b.limitCents, currency: user.currency, symbol: false)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func save() async {
        guard let categoryId, let limitCents else { return }
        busy = true
        defer { busy = false }
        do {
            let _: BudgetActualOut = try await APIClient.shared.put(
                "budgets/\(categoryId)", body: BudgetUpsertIn(limitCents: limitCents)
            )
            onSaved()
            dismiss()
        } catch {
            self.error = error.displayMessage
        }
    }
}

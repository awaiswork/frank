import SwiftUI

/// Repeating (`pages/Recurring.tsx`). A template is a schedule, not money: occurrences
/// become ordinary transactions on the day they fall due and not a moment earlier.
struct RecurringView: View {
    let user: UserOut

    @Environment(LedgerEvents.self) private var ledger
    @State private var items: [RecurringOut]?
    @State private var detected: [DetectedRecurringOut] = []
    @State private var upcoming: [UpcomingOut] = []
    @State private var dismissed: Set<String> = []
    @State private var adding = false
    @State private var failed: String?

    var body: some View {
        let rows = items ?? []
        VStack(alignment: .leading, spacing: 24) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Repeating").font(.display(24)).tracking(-0.48).foregroundStyle(Color.ink)
                    Text("Rent, salary, subscriptions. Frankly logs them on the day, so you don't have to.")
                        .font(.body(14.5)).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if !rows.isEmpty && !adding {
                    Button("Add one") { adding = true }.buttonStyle(.secondary)
                }
            }

            if adding {
                AddRecurring(user: user) { saved in
                    adding = false
                    if saved { ledger.changed() }
                }
            }

            if let failed, items == nil {
                ErrorStateView(message: failed) { await load() }
            } else if items != nil && rows.isEmpty && !adding {
                EmptyState(title: "Nothing repeating yet", hint: "Add the things that turn up every month and they'll log themselves.")
                Button("Add your first one") { adding = true }.buttonStyle(.primary)
            } else if items == nil {
                WakingUpProgress().frame(maxWidth: .infinity).padding(.vertical, 40)
            }

            noticed
            group("Going out", rows.filter { $0.kind == .expense })
            group("Coming in", rows.filter { $0.kind == .income })
            if !rows.isEmpty && !upcoming.isEmpty { stillToCome }
        }
        .pageScroll { await load() }
        .task(id: ledger.version) { await load() }
    }

    private func load() async {
        async let i = API.recurring()
        async let d = API.detectedRecurring()
        async let u = API.upcoming()
        do {
            items = try await i
            failed = nil
        } catch {
            failed = error.displayMessage
        }
        detected = (try? await d) ?? detected
        upcoming = (try? await u) ?? upcoming
    }

    // MARK: Noticed

    /// Repeats the ledger shows that nobody declared, stated as evidence (how many times,
    /// since when, at what price) so they can be disagreed with. Nothing is created
    /// without a tap: a guess turned into a template would hold back money unasked.
    @ViewBuilder
    private var noticed: some View {
        let found = detected.filter { !dismissed.contains($0.label) }
        if !found.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel("Frankly noticed")
                Card {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("These look like they repeat, and aren't on your list. Adding one lets Frankly log it on the day and count it in what's still to come.")
                            .font(.body(13.5)).lineSpacing(3).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                        ForEach(found, id: \.label) { d in
                            Hairline()
                            NoticedRow(item: d, timezone: user.timezone) {
                                dismissed.insert(d.label)
                            } added: {
                                ledger.changed()
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func group(_ label: String, _ list: [RecurringOut]) -> some View {
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(label)
                Card {
                    VStack(spacing: 16) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, item in
                            TemplateRow(item: item, timezone: user.timezone) { ledger.changed() }
                            if i < list.count - 1 { Hairline() }
                        }
                    }
                }
            }
        }
    }

    /// Expenses here are already held back from safe-to-spend, so this is where to check
    /// what that figure accounts for, and skip anything that won't happen.
    private var stillToCome: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel("Still to come")
            Card {
                VStack(spacing: 16) {
                    ForEach(Array(upcoming.enumerated()), id: \.offset) { i, item in
                        UpcomingRow(item: item, timezone: user.timezone) { ledger.changed() }
                        if i < upcoming.count - 1 { Hairline() }
                    }
                }
            }
        }
    }
}

private func cadenceWord(_ c: Cadence) -> String {
    switch c {
    case .weekly: "a week"
    case .monthly: "a month"
    case .yearly: "a year"
    }
}

private struct NoticedRow: View {
    let item: DetectedRecurringOut
    let timezone: String?
    let dismiss: () -> Void
    let added: () -> Void
    @Environment(\.currency) private var currency
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Ledger.titleCase(item.label)).font(.body(14.5, .medium)).foregroundStyle(Color.ink).lineLimit(1)
                (Text(Money.format(item.amountCents, currency: currency)).font(.num(12.5))
                 + Text(" \(cadenceWord(item.cadence)) · ")
                 + Text("\(item.occurrences)").font(.num(12.5))
                 + Text(" times since \(CalendarDate.monthLabel(String(item.firstOn.prefix(7)))) · next around \(CalendarDate.shortDate(item.nextExpectedOn, timezone: timezone))"))
                    .font(.body(12.5)).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button("Add it") { Task { await add() } }.buttonStyle(.secondary).disabled(busy)
                Button("Not this", action: dismiss)
                    .font(.body(13, .semibold)).foregroundStyle(Color.muted).buttonStyle(.plain)
                    .accessibilityLabel("Ignore \(item.label)")
            }
            ErrorText(message: error)
        }
    }

    private func add() async {
        busy = true
        defer { busy = false }
        do {
            // From the next one it expects, not today: starting today would log a charge
            // that has not happened.
            try await API.createRecurring(RecurringCreate(
                name: Ledger.titleCase(item.label), kind: .expense, amountCents: item.amountCents,
                cadence: item.cadence, startOn: item.nextExpectedOn, categoryId: item.categoryId, accountId: item.accountId
            ))
            added()
        } catch {
            self.error = error.displayMessage
        }
    }
}

private struct TemplateRow: View {
    let item: RecurringOut
    let timezone: String?
    let changed: () -> Void
    @State private var open = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { withAnimation(.frankly(0.25)) { open.toggle() } } label: {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name).font(.body(15, .semibold)).foregroundStyle(Color.ink).lineLimit(1)
                        Text("\(item.cadence.rawValue) · next \(item.nextOn.map { CalendarDate.dayMonth($0, timezone: timezone) } ?? "finished")")
                            .font(.body(13)).foregroundStyle(Color.muted)
                    }
                    Spacer(minLength: 8)
                    MoneyText(cents: item.amountCents, tone: item.kind == .income ? .go : .default, size: 16)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(open ? "Hide options" : "Show options")

            if open {
                HStack(spacing: 10) {
                    Text("Since \(CalendarDate.dayMonth(item.startOn, timezone: timezone))").font(.body(13)).foregroundStyle(Color.muted)
                    Spacer()
                    Button("Stop") { run { try await API.stopRecurring(item.id) } }.buttonStyle(.ghost)
                    // Deleting removes the schedule, not the money it already logged: those
                    // are real transactions, and the rent really was paid.
                    Button("Delete") { run { try await API.deleteRecurring(item.id) } }.buttonStyle(.ghost)
                }
            }
            ErrorText(message: error)
        }
    }

    private func run(_ op: @escaping () async throws -> Void) {
        Task {
            do { try await op(); changed() } catch { self.error = error.displayMessage }
        }
    }
}

private struct UpcomingRow: View {
    let item: UpcomingOut
    let timezone: String?
    let changed: () -> Void
    @State private var busy = false

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.body(15, .semibold))
                    .strikethrough(item.skipped)
                    .foregroundStyle(item.skipped ? Color.faint : Color.ink)
                    .lineLimit(1)
                Text(CalendarDate.dayMonth(item.occursOn, timezone: timezone)).font(.body(13)).foregroundStyle(Color.muted)
            }
            Spacer(minLength: 8)
            MoneyText(cents: item.amountCents, tone: item.skipped ? .muted : item.kind == .income ? .go : .default, size: 15)
            Button(item.skipped ? "Undo" : "Skip") {
                busy = true
                Task {
                    try? await API.skip(item.templateId, on: item.occursOn, skip: !item.skipped)
                    busy = false
                    changed()
                }
            }
            .buttonStyle(.ghost)
            .disabled(busy)
        }
    }
}

private struct AddRecurring: View {
    let user: UserOut
    let done: (Bool) -> Void

    @State private var categories: [CategoryOut] = []
    @State private var accounts: [AccountOut] = []
    @State private var name = ""
    @State private var kind: Kind = .expense
    @State private var amount = ""
    @State private var cadence: Cadence = .monthly
    @State private var startOn = ""
    @State private var categoryId = ""
    @State private var accountId = ""
    @State private var busy = false
    @State private var error: String?

    private var cents: Int64? { Money.parseCents(amount, currency: user.currency) }
    private var pickable: [CategoryOut] { categories.filter { $0.kind == kind } }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 16) {
                PillSwitch(options: [(Kind.expense, "Going out"), (.income, "Coming in")],
                           selection: Binding(get: { kind }, set: { kind = $0; categoryId = "" }))
                Field(label: "What is it?") { FranklyTextField(placeholder: kind == .income ? "Salary" : "Rent", text: $name) }
                Field(label: "How much?") { FranklyTextField(placeholder: "800", text: $amount, keyboard: .decimalPad, numeric: true) }
                Field(label: "How often?") {
                    SelectField(options: [(Cadence.weekly, "Every week"), (.monthly, "Every month"), (.yearly, "Every year")],
                                selection: $cadence, accessibilityLabel: "How often")
                }
                Field(label: "Starting") { DateField(iso: $startOn, timezone: user.timezone) }
                if !pickable.isEmpty {
                    Field(label: "Category") {
                        SelectField(options: [("", "No category")] + pickable.map { ($0.id, $0.name) }, selection: $categoryId, accessibilityLabel: "Category")
                    }
                }
                let usable = accounts.filter(\.isSpendable)
                if !usable.isEmpty {
                    Field(label: kind == .income ? "Into" : "Out of") {
                        SelectField(options: [("", "No account")] + usable.map { ($0.id, $0.name) }, selection: $accountId, accessibilityLabel: "Account")
                    }
                }
                // The honest bit: a schedule, which spends nothing today.
                Text("Frankly logs each one on the day it's due — never before, so nothing counts as spent until it has been. Backdating the start date logs the ones already past.")
                    .font(.body(13)).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button(busy ? "Saving…" : "Add it") { Task { await submit() } }
                        .buttonStyle(.primary)
                        .disabled(busy || name.trimmingCharacters(in: .whitespaces).isEmpty || cents == nil)
                    Button("Cancel") { done(false) }.buttonStyle(.ghost)
                }
                ErrorText(message: error)
            }
        }
        .onAppear { if startOn.isEmpty { startOn = CalendarDate.today(user.timezone) } }
        .task {
            categories = (try? await API.categories()) ?? []
            accounts = (try? await API.accounts())?.accounts ?? []
        }
    }

    private func submit() async {
        guard let cents else { return }
        busy = true
        defer { busy = false }
        do {
            try await API.createRecurring(RecurringCreate(
                name: name.trimmingCharacters(in: .whitespaces), kind: kind, amountCents: cents, cadence: cadence,
                startOn: startOn, categoryId: categoryId.isEmpty ? nil : categoryId, accountId: accountId.isEmpty ? nil : accountId
            ))
            done(true)
        } catch {
            self.error = "Couldn't save — try again."
        }
    }
}

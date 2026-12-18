import SwiftUI

/// Lending (`pages/Lending.tsx`): who owes you, and who you owe. Everything here writes
/// an ordinary transfer between one of your accounts and the person's, so nothing can
/// reach a spending report: lending moves money, it does not lose it. The person's
/// balance *is* the amount outstanding, and its sign is the direction.
struct LendingView: View {
    let user: UserOut

    @Environment(LedgerEvents.self) private var ledger
    @State private var accounts: [AccountOut]?
    @State private var lending = false
    @State private var failed: String?

    var body: some View {
        let all = accounts ?? []
        let people = all.filter { $0.type == .person }
        let spendable = all.filter { $0.type != .person }
        let settled = people.filter { $0.balanceCents == 0 }

        VStack(alignment: .leading, spacing: 24) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Lending").font(.display(24)).tracking(-0.48).foregroundStyle(Color.ink)
                    Text("Money that's yours but isn't with you, and money that isn't yours but is.")
                        .font(.body(14.5)).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if !spendable.isEmpty && !lending {
                    Button("Record one") { lending = true }.buttonStyle(.secondary)
                }
            }

            if accounts == nil {
                if let failed { ErrorStateView(message: failed) { await load() } } else { WakingUpProgress().frame(maxWidth: .infinity).padding(.vertical, 40) }
            } else if spendable.isEmpty {
                EmptyState(title: "Add an account first", hint: "Lending moves money out of somewhere, so Frankly needs to know where from.")
            } else if lending {
                LendForm(accounts: spendable) { saved in
                    lending = false
                    if saved { ledger.changed() }
                }
            }

            if accounts != nil && people.isEmpty && !lending && !spendable.isEmpty {
                EmptyState(title: "Nothing outstanding", hint: "Lent someone a tenner? Record it and Frankly will keep track of what comes back.")
            }

            group("Owes you", people.filter { $0.balanceCents > 0 }, spendable)
            group("You owe", people.filter { $0.balanceCents < 0 }, spendable)

            if !settled.isEmpty {
                Text("\(settled.count) settled \(settled.count == 1 ? "person" : "people") — \(settled.map(\.name).joined(separator: ", ")). Archive them on Wealth when you're done.")
                    .font(.body(13)).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .pageScroll { await load() }
        .task(id: ledger.version) { await load() }
    }

    private func load() async {
        do {
            accounts = try await API.accounts().accounts
            failed = nil
        } catch {
            failed = error.displayMessage
        }
    }

    @ViewBuilder
    private func group(_ label: String, _ people: [AccountOut], _ spendable: [AccountOut]) -> some View {
        if !people.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(label)
                Card {
                    VStack(spacing: 16) {
                        ForEach(Array(people.enumerated()), id: \.element.id) { i, p in
                            PersonRow(person: p, accounts: spendable, timezone: user.timezone) { ledger.changed() }
                            if i < people.count - 1 { Hairline() }
                        }
                    }
                }
            }
        }
    }
}

private struct PersonRow: View {
    let person: AccountOut
    let accounts: [AccountOut]
    let timezone: String?
    let changed: () -> Void
    @State private var settling = false

    var body: some View {
        let theyOweYou = person.balanceCents > 0
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text(person.name).font(.body(15, .semibold)).foregroundStyle(Color.ink).lineLimit(1)
                Spacer(minLength: 8)
                MoneyText(cents: abs(person.balanceCents), tone: theyOweYou ? .go : .over, size: 16)
                Button(theyOweYou ? "Paid back" : "Pay back") { withAnimation(.frankly(0.25)) { settling.toggle() } }
                    .buttonStyle(.secondary)
            }
            if settling {
                Settle(person: person, accounts: accounts, timezone: timezone) { saved in
                    settling = false
                    if saved { changed() }
                }
            }
        }
    }
}

private struct Settle: View {
    let person: AccountOut
    let accounts: [AccountOut]
    let timezone: String?
    let done: (Bool) -> Void

    @Environment(\.currency) private var currency
    @State private var amount = ""
    @State private var accountId = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        let outstanding = abs(person.balanceCents)
        let theyOweYou = person.balanceCents > 0
        let cents = Money.parseCents(amount, currency: currency)
        InsetPanel {
            VStack(alignment: .leading, spacing: 10) {
                Field(label: "How much?") { FranklyTextField(placeholder: "", text: $amount, keyboard: .decimalPad, numeric: true) }
                Field(label: theyOweYou ? "into" : "from") {
                    SelectField(options: accounts.map { ($0.id, $0.name) }, selection: $accountId, height: 44, fontSize: 14, accessibilityLabel: "Account")
                }
                if let cents, cents > outstanding {
                    Text("That's more than the \(Money.format(outstanding, currency: currency)) outstanding — the rest will flip the balance the other way.")
                        .font(.body(13)).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 10) {
                    Button(busy ? "Saving…" : "Record it") { Task { await submit(cents: cents, theyOweYou: theyOweYou) } }
                        .buttonStyle(.primary)
                        .disabled(busy || (cents ?? 0) <= 0)
                    Button("Cancel") { done(false) }.buttonStyle(.ghost)
                }
                ErrorText(message: error)
            }
        }
        .onAppear {
            // The whole balance, because settling in full is the common case.
            amount = Ledger.inputString(outstanding, currency: currency)
            accountId = accounts.first?.id ?? ""
        }
    }

    private func submit(cents: Int64?, theyOweYou: Bool) async {
        guard let cents, cents > 0, !accountId.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            // Repayment runs opposite to the loan: back from them when they owed you,
            // out to them when you owed.
            _ = try await API.createTransaction(TransactionCreate(
                kind: .transfer,
                accountId: theyOweYou ? person.id : accountId,
                counterAccountId: theyOweYou ? accountId : person.id,
                amountCents: cents,
                description: theyOweYou ? "\(person.name) paid back" : "Paid back \(person.name)",
                occurredOn: CalendarDate.today(timezone)
            ))
            done(true)
        } catch {
            self.error = "Couldn't save — try again."
        }
    }
}

private struct LendForm: View {
    let accounts: [AccountOut]
    let done: (Bool) -> Void

    @Environment(\.currency) private var currency
    @State private var person = ""
    @State private var amount = ""
    @State private var accountId = ""
    @State private var borrowing = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        let cents = Money.parseCents(amount, currency: currency)
        Card {
            VStack(alignment: .leading, spacing: 16) {
                PillSwitch(options: [(false, "I lent"), (true, "I borrowed")], selection: $borrowing)
                Field(label: "Who?") { FranklyTextField(placeholder: "Sam", text: $person, autocap: .words) }
                Field(label: "How much?") { FranklyTextField(placeholder: "50", text: $amount, keyboard: .decimalPad, numeric: true) }
                Field(label: borrowing ? "into" : "out of") {
                    SelectField(options: accounts.map { ($0.id, $0.name) }, selection: $accountId, fontSize: 14, accessibilityLabel: "Account")
                }
                // The thing people worry about: this is not spending, the money is just elsewhere.
                Text(borrowing ? "Frankly records what you owe. It won't count as income." : "Frankly records what you're owed. It won't count as spending.")
                    .font(.body(13)).foregroundStyle(Color.muted)
                HStack(spacing: 10) {
                    Button(busy ? "Saving…" : "Record it") { Task { await submit(cents) } }
                        .buttonStyle(.primary)
                        .disabled(busy || person.trimmingCharacters(in: .whitespaces).isEmpty || (cents ?? 0) <= 0)
                    Button("Cancel") { done(false) }.buttonStyle(.ghost)
                }
                ErrorText(message: error)
            }
        }
        .onAppear { if accountId.isEmpty { accountId = accounts.first?.id ?? "" } }
    }

    private func submit(_ cents: Int64?) async {
        guard let cents, cents > 0, !accountId.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            try await API.lend(LendIn(person: person.trimmingCharacters(in: .whitespaces), amountCents: cents, accountId: accountId, borrowing: borrowing))
            done(true)
        } catch {
            self.error = "Couldn't save — you may already have an account with that name."
        }
    }
}

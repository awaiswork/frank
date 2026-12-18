import SwiftUI

/// The one capture sheet. A new entry opens the web's quick-add (`components/QuickAdd.tsx`):
/// amount first, one tap to categorise, done. An existing one opens the edit form.
struct CaptureSheet: View {
    let user: UserOut
    let request: CaptureRequest

    var body: some View {
        switch request {
        case .new(let prefill): QuickAdd(user: user, prefill: prefill)
        case .edit(let tx): TransactionEditView(user: user, tx: tx)
        }
    }
}

/// The account the sheet opens on, per user and per device (`lib/lastAccount.ts`).
enum LastAccount {
    private static func key(_ userId: String) -> String { "frankly-last-account:\(userId)" }
    static func get(_ userId: String) -> String? { UserDefaults.standard.string(forKey: key(userId)) }
    static func remember(_ userId: String, _ accountId: String) { UserDefaults.standard.set(accountId, forKey: key(userId)) }
}

private struct Logged {
    let id: String
    let amountCents: Int64
    let kind: TxKind
    let categoryName: String?
}

private struct QuickAdd: View {
    let user: UserOut
    let prefill: CapturePrefill

    @Environment(\.dismiss) private var dismiss
    @Environment(LedgerEvents.self) private var ledger

    @State private var categories: [CategoryOut] = []
    @State private var accounts: [AccountOut] = []
    @State private var monthItems: [TransactionOut] = []
    @State private var labels: [LabelSuggestion] = []

    @State private var amount = ""
    @State private var kind: TxKind = .expense
    /// Three states: nil = the user hasn't said; .some(nil) = said "none"; .some(id) = a choice.
    @State private var pickedCategory: String??
    @State private var pickedAccount: String?
    @State private var pickedCounter: String?
    @State private var foreignCode = ""
    @State private var foreignCharged = ""
    @State private var description = ""
    @State private var occurredOn = ""
    @State private var showAllCategories = false
    @State private var error: String?
    @State private var saving = false
    @State private var logged: Logged?
    @State private var closeTask: Task<Void, Never>?

    private let topCategories = 6

    private var currency: String { user.currency }
    private var cents: Int64? { Money.parseCents(amount, currency: currency) }
    private var chargedCents: Int64? {
        foreignCode.trimmingCharacters(in: .whitespaces).isEmpty ? nil : Money.parseCents(foreignCharged, currency: currency)
    }
    private var openAccounts: [AccountOut] { accounts.filter(\.isSpendable) }
    private var canTransfer: Bool { openAccounts.count > 1 }
    private var categoryKind: Kind { kind == .income ? .income : .expense }
    private var ranked: [CategoryOut] { Ledger.rankCategories(categories, transactions: monthItems, kind: categoryKind) }
    private var visible: [CategoryOut] { showAllCategories ? ranked : Array(ranked.prefix(topCategories)) }
    private var remembered: String? { Ledger.suggestCategory(description, suggestions: labels, available: ranked) }

    /// The user's tap always wins; the suggestion only fills the gap before there is one.
    private var categoryId: String? {
        if let picked = pickedCategory { return picked }
        return kind == .transfer ? nil : remembered
    }

    private var accountId: String? {
        if let picked = pickedAccount, openAccounts.contains(where: { $0.id == picked }) { return picked }
        guard !openAccounts.isEmpty else { return nil }
        let last = LastAccount.get(user.id)
        return (openAccounts.first { $0.id == last } ?? openAccounts[0]).id
    }

    private var destinations: [AccountOut] { openAccounts.filter { $0.id != accountId } }

    private var counterAccountId: String? {
        guard kind == .transfer else { return nil }
        if let picked = pickedCounter, destinations.contains(where: { $0.id == picked }) { return picked }
        return destinations.first?.id
    }

    var body: some View {
        Group {
            if let logged {
                LoggedFlash(logged: logged, undo: undo, another: another, done: { dismiss() })
            } else {
                form
            }
        }
        .task { await load() }
        .onAppear {
            occurredOn = CalendarDate.today(user.timezone)
            kind = prefill.kind
            if let c = prefill.amountCents { amount = Ledger.inputString(c, currency: currency) }
            if let c = prefill.categoryId { pickedCategory = .some(c) }
            pickedAccount = prefill.accountId
            description = prefill.description ?? ""
        }
        .onDisappear { closeTask?.cancel() }
    }

    private var form: some View {
        ScrollView {
            VStack(spacing: 0) {
                header
                amountRow.padding(.top, 28).padding(.bottom, 20)
                if !openAccounts.isEmpty { accountSentence.padding(.bottom, 16) }
                foreign.padding(.bottom, 16)
                if kind != .transfer {
                    categoriesBlock.padding(.bottom, 16)
                }
                details.padding(.bottom, 16)
                keypad.padding(.bottom, 12)
                ErrorText(message: error).padding(.horizontal, 16).padding(.bottom, 8)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button {
                Task { await submit() }
            } label: {
                Text(saving ? "Saving…" : cents.map { "Log \(Money.format($0, currency: currency))" } ?? "Enter an amount")
            }
            .buttonStyle(.primary(height: 48, fullWidth: true))
            .disabled(cents == nil || saving)
            .padding(16)
            .background(Color.surface)
            .overlay(alignment: .top) { Hairline() }
        }
    }

    private var header: some View {
        let kinds: [TxKind] = [.expense, .income, .refund] + (canTransfer ? [.transfer] : [])
        return HStack {
            ScrollView(.horizontal, showsIndicators: false) {
                PillSwitch(
                    options: kinds.map { ($0, $0.rawValue.capitalized) },
                    selection: Binding(get: { kind }, set: { kind = $0; pickedCategory = nil })
                )
            }
            Spacer(minLength: 8)
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.muted)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.tap)
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, 16)
        .padding(.top, 20)
        .padding(.bottom, 12)
        .overlay(alignment: .bottom) { Hairline() }
    }

    private var amountRow: some View {
        let convention = Money.convention(for: currency)
        return HStack(alignment: .center, spacing: 6) {
            Text(kind == .income ? "+" : Money.minus)
                .font(.num(30, .medium))
                .foregroundStyle(amount.isEmpty ? Color.faint : Color.muted)
            if convention.lead {
                Text(convention.mark).font(.num(30, .medium)).foregroundStyle(Color.muted)
            }
            Text(amount.isEmpty ? "0\(convention.decimal)00" : amount)
                .font(.num(52, .semibold, relativeTo: .largeTitle))
                .tracking(-1.5)
                .foregroundStyle(amount.isEmpty ? Color.faint : Color.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            if !convention.lead {
                Text(convention.mark).font(.num(30, .medium)).foregroundStyle(Color.muted)
            }
        }
        .padding(.horizontal, 16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(cents.map { "Amount \(Money.spoken($0, currency: currency))" } ?? "Amount, empty")
    }

    /// "23,50 € from Everyday": the account reads as part of the amount, and the
    /// preposition follows the direction money moves.
    private var accountSentence: some View {
        let preposition = kind == .income || kind == .refund ? "to" : "from"
        return FlowLayout(spacing: 8) {
            if openAccounts.count == 1 {
                (Text("\(preposition) ") + Text(openAccounts[0].name).foregroundColor(.ink2))
                    .font(.body(13)).foregroundStyle(Color.muted)
            } else {
                HStack(spacing: 8) {
                    Text(preposition).font(.body(13)).foregroundStyle(Color.muted)
                    SelectField(
                        options: openAccounts.map { ($0.id, $0.name) },
                        selection: Binding(get: { accountId ?? "" }, set: { pickedAccount = $0 }),
                        height: 36, fontSize: 13, accessibilityLabel: "Account"
                    )
                    .fixedSize()
                }
            }
            if kind == .transfer {
                HStack(spacing: 8) {
                    Text("to").font(.body(13)).foregroundStyle(Color.muted)
                    SelectField(
                        options: destinations.map { ($0.id, $0.name) },
                        selection: Binding(get: { counterAccountId ?? "" }, set: { pickedCounter = $0 }),
                        height: 36, fontSize: 13, accessibilityLabel: "Destination account"
                    )
                    .fixedSize()
                }
            }
        }
        .padding(.horizontal, 16)
    }

    /// Paid in something else? Off the main path: almost every entry is your own money.
    @ViewBuilder
    private var foreign: some View {
        if foreignCode.isEmpty {
            Button {
                foreignCode = "USD"
            } label: {
                Text("Paid in another currency?").font(.body(13)).underline().foregroundStyle(Color.muted)
            }
            .buttonStyle(.tap)
        } else {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    TextField("", text: Binding(get: { foreignCode }, set: { foreignCode = String($0.uppercased().prefix(3)) }),
                              prompt: Text("USD").foregroundStyle(Color.faint))
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .multilineTextAlignment(.center)
                        .frame(width: 64)
                        .fieldBox(height: 36, numeric: true, fontSize: 13)
                        .accessibilityLabel("Currency")
                    TextField("", text: $foreignCharged, prompt: Text("charged").foregroundStyle(Color.faint))
                        .keyboardType(.decimalPad)
                        .frame(width: 96)
                        .fieldBox(height: 36, numeric: true, fontSize: 13)
                        .accessibilityLabel("Charged in your currency")
                    Button {
                        foreignCode = ""
                        foreignCharged = ""
                    } label: {
                        Text("cancel").font(.body(13)).underline().foregroundStyle(Color.muted)
                    }
                    .buttonStyle(.tap)
                }
                Text(chargedCents != nil ? "Frankly will use what you were charged." : "Leave blank and Frankly uses the day's published rate.")
                    .font(.body(12.5))
                    .foregroundStyle(Color.muted)
            }
            .padding(.horizontal, 16)
        }
    }

    private var categoriesBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            if pickedCategory == nil, let id = categoryId, let name = ranked.first(where: { $0.id == id })?.name {
                (Text("Filed under ") + Text(name).font(.body(12.5, .semibold)).foregroundColor(.ink2) + Text(" last time — tap to change."))
                    .font(.body(12.5))
                    .foregroundStyle(Color.muted)
            }
            FlowLayout(spacing: 8) {
                ForEach(visible) { c in
                    let on = categoryId == c.id
                    let tint = categoryColor(c.name, c.color)
                    Chip(label: c.name, active: on, dot: tint, activeTint: tint) {
                        pickedCategory = .some(on ? nil : c.id)
                    }
                }
                if !showAllCategories && ranked.count > topCategories {
                    Button { showAllCategories = true } label: {
                        Text("more…")
                            .font(.body(13.5, .medium))
                            .foregroundStyle(Color.muted)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .overlay(Capsule().strokeBorder(Color.line2, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                    }
                    .buttonStyle(.tap)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
    }

    private var details: some View {
        let today = CalendarDate.today(user.timezone)
        let yesterday = CalendarDate.shiftDays(today, -1, timezone: user.timezone)
        return VStack(spacing: 10) {
            FranklyTextField(placeholder: "What was it? (optional)", text: $description, fontSize: 15)
            HStack(spacing: 8) {
                ForEach([("Today", today), ("Yesterday", yesterday)], id: \.0) { label, iso in
                    Button { occurredOn = iso } label: {
                        Text(label)
                            .font(.body(13, .medium))
                            .foregroundStyle(occurredOn == iso ? Color.ink : Color.muted)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .overlay(Capsule().strokeBorder(occurredOn == iso ? Color.ink2 : Color.line2))
                    }
                    .buttonStyle(.tap)
                }
                Spacer()
                DateField(iso: $occurredOn, timezone: user.timezone, height: 36).fixedSize()
            }
        }
        .padding(.horizontal, 16)
    }

    /// Digits, the currency's decimal, and backspace, laid out as a phone keypad. The OS
    /// keyboard would cover the sheet; this keeps everything on screen.
    private var keypad: some View {
        let decimal = Money.convention(for: currency).decimal
        let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", decimal, "0", "⌫"]
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
            ForEach(keys, id: \.self) { key in
                Button { tap(key, decimal: decimal) } label: {
                    Group {
                        if key == "⌫" {
                            Image(systemName: "delete.left").font(.system(size: 20, weight: .medium))
                        } else {
                            Text(key).font(.num(22, .medium))
                        }
                    }
                    .foregroundStyle(Color.ink)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(Color.inset, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(KeyPress())
                .accessibilityLabel(key == "⌫" ? "Delete" : key)
            }
        }
        .padding(.horizontal, 16)
    }

    private struct KeyPress: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
        }
    }

    private func tap(_ key: String, decimal: String) {
        error = nil
        if key == "⌫" { amount = String(amount.dropLast()); return }
        if key == decimal {
            if !amount.contains(decimal) { amount = (amount.isEmpty ? "0" : amount) + decimal }
            return
        }
        // Two decimals at most, and no pile of leading zeros.
        if let range = amount.range(of: decimal), amount[range.upperBound...].count >= 2 { return }
        amount = amount == "0" ? key : amount + key
        if amount.count > 12 { amount = String(amount.dropLast()) }
    }

    // MARK: Data

    private func load() async {
        let month = CalendarDate.currentMonth(user.timezone)
        async let c = API.categories()
        async let a = API.accounts()
        async let t = API.transactions(month: month)
        async let l = API.labels()
        categories = (try? await c) ?? []
        accounts = (try? await a)?.accounts ?? []
        monthItems = (try? await t)?.items ?? []
        labels = (try? await l) ?? []
    }

    private func submit() async {
        guard let cents else { error = "Enter an amount."; return }
        saving = true
        defer { saving = false }
        let category = ranked.first { $0.id == categoryId }
        let typed = description.trimmingCharacters(in: .whitespaces)
        // Optional on purpose: chasing people for a label is what stops them logging.
        let fallback: String = typed.isEmpty
            ? (kind == .transfer ? "Moved between accounts" : category?.name
                ?? (kind == .income ? "Income" : kind == .refund ? "Refund" : "Expense"))
            : typed
        let code = foreignCode.trimmingCharacters(in: .whitespaces).uppercased()
        let body = TransactionCreate(
            kind: kind,
            currency: code.isEmpty ? nil : code,
            baseAmountCents: chargedCents,
            accountId: accountId,
            counterAccountId: counterAccountId,
            amountCents: cents,
            description: fallback,
            occurredOn: occurredOn,
            categoryId: kind == .transfer ? nil : categoryId
        )
        do {
            let tx = try await API.createTransaction(body)
            if let accountId { LastAccount.remember(user.id, accountId) }
            ledger.changed()
            withAnimation(.frankly(0.3)) {
                logged = Logged(id: tx.id, amountCents: cents, kind: kind, categoryName: category?.name)
            }
            closeTask = Task {
                try? await Task.sleep(for: .milliseconds(2600))
                if !Task.isCancelled { dismiss() }
            }
        } catch {
            self.error = (error as? APIError)?.status == 422 || (error as? APIError)?.status == 400
                ? error.displayMessage : "Couldn't save — try again."
        }
    }

    private func undo() {
        closeTask?.cancel()
        if let id = logged?.id {
            Task {
                try? await API.deleteTransaction(id)
                ledger.changed()
            }
        }
        dismiss()
    }

    private func another() {
        closeTask?.cancel()
        amount = ""
        description = ""
        pickedCategory = nil
        occurredOn = CalendarDate.today(user.timezone)
        error = nil
        showAllCategories = false
        withAnimation(.frankly(0.3)) { logged = nil }
        Task {
            monthItems = (try? await API.transactions(month: CalendarDate.currentMonth(user.timezone)))?.items ?? monthItems
        }
    }
}

/// The beat after saving: confirm what landed, and make undo the easy option.
private struct LoggedFlash: View {
    let logged: Logged
    let undo: () -> Void
    let another: () -> Void
    let done: () -> Void
    @Environment(\.currency) private var currency
    @State private var ticked = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: "checkmark")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(Color.go)
                .frame(width: 56, height: 56)
                .background(Color.goSoft, in: Circle())
                .scaleEffect(ticked || reduceMotion ? 1 : 0.5)
                .opacity(ticked || reduceMotion ? 1 : 0)
                .padding(.bottom, 8)
            Text(Money.format(logged.amountCents, currency: currency, signed: logged.kind == .income))
                .font(.num(28, .semibold))
                .tracking(-0.56)
                .foregroundStyle(Color.ink)
            Text((logged.kind == .transfer ? "Moved" : logged.kind == .income ? "Income logged" : "Logged")
                 + (logged.categoryName.map { " · \($0)" } ?? ""))
                .font(.body(14))
                .foregroundStyle(Color.muted)
            HStack(spacing: 8) {
                Button("Undo", action: undo).buttonStyle(.secondary(fullWidth: true))
                Button("Log another", action: another).buttonStyle(.primary(fullWidth: true))
            }
            .padding(.top, 20)
            Button(action: done) {
                Text("Done").font(.body(13, .medium)).foregroundStyle(Color.faint)
            }
            .buttonStyle(.tap)
            .padding(.top, 12)
            Spacer()
        }
        .padding(.horizontal, 24)
        .padding(.top, 48)
        .onAppear { withAnimation(.frankly(0.25)) { ticked = true } }
    }
}

// MARK: - Edit

/// Editing an existing expense or income. The amount is shown, not editable: the server's
/// `PATCH` does not restate `base_amount_cents`, which every report sums, so a changed
/// amount would leave totals wrong. Delete and log again to change it.
private struct TransactionEditView: View {
    let user: UserOut
    let tx: TransactionOut

    @Environment(\.dismiss) private var dismiss
    @Environment(LedgerEvents.self) private var ledger
    @State private var categories: [CategoryOut] = []
    @State private var accounts: [AccountOut] = []
    @State private var description = ""
    @State private var categoryId = ""
    @State private var accountId = ""
    @State private var occurredOn = ""
    @State private var busy = false
    @State private var error: String?
    @State private var confirmDelete = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(tx.kind == .income ? "Edit income" : "Edit expense")
                        .font(.display(22)).foregroundStyle(Color.ink)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.muted)
                            .frame(width: 36, height: 36)
                    }
                    .buttonStyle(.tap)
                    .accessibilityLabel("Close")
                }
                VStack(alignment: .leading, spacing: 4) {
                    MoneyText(cents: tx.kind == .income ? tx.baseAmountCents : -tx.baseAmountCents, signed: tx.kind == .income,
                              tone: tx.kind == .income ? .go : .default, size: 34)
                    Text("To change the amount, delete this and log it again.")
                        .font(.body(12.5)).foregroundStyle(Color.muted)
                }
                Field(label: "Description") {
                    FranklyTextField(placeholder: "", text: $description)
                }
                Field(label: "Category") {
                    SelectField(
                        options: [("", "No category")] + categories.filter { $0.kind.rawValue == tx.kind.rawValue }.map { ($0.id, $0.name) },
                        selection: $categoryId, accessibilityLabel: "Category"
                    )
                }
                Field(label: tx.kind == .income ? "Into" : "Out of") {
                    SelectField(
                        options: [("", "No account")] + accounts.filter { $0.isSpendable || $0.id == tx.accountId }.map { ($0.id, $0.name) },
                        selection: $accountId, accessibilityLabel: "Account"
                    )
                }
                Field(label: "Date") {
                    DateField(iso: $occurredOn, timezone: user.timezone)
                }
                ErrorText(message: error)
                Button(busy ? "Saving…" : "Save changes") { Task { await save() } }
                    .buttonStyle(.primary(fullWidth: true))
                    .disabled(busy || description.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Delete") { confirmDelete = true }
                    .buttonStyle(.secondary(fullWidth: true))
            }
            .padding(16)
            .padding(.top, 8)
        }
        .confirmationDialog("Delete this entry?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await delete() } }
        }
        .task {
            description = tx.description
            categoryId = tx.categoryId ?? ""
            accountId = tx.accountId ?? ""
            occurredOn = tx.occurredOn
            categories = (try? await API.categories()) ?? []
            accounts = (try? await API.accounts())?.accounts ?? []
        }
    }

    /// `PATCH` with explicit nulls, so "no category" clears it rather than being ignored.
    private struct Patch: Encodable {
        let description: String
        let occurredOn: String
        let categoryId: String?
        let accountId: String?

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(description, forKey: .description)
            try c.encode(occurredOn, forKey: .occurredOn)
            try c.encode(categoryId, forKey: .categoryId)
            try c.encode(accountId, forKey: .accountId)
        }

        enum CodingKeys: String, CodingKey { case description, occurredOn, categoryId, accountId }
    }

    private func save() async {
        busy = true
        defer { busy = false }
        do {
            let _: TransactionOut = try await APIClient.shared.patch("transactions/\(tx.id)", body: Patch(
                description: description.trimmingCharacters(in: .whitespaces),
                occurredOn: occurredOn,
                categoryId: categoryId.isEmpty ? nil : categoryId,
                accountId: accountId.isEmpty ? nil : accountId
            ))
            ledger.changed()
            dismiss()
        } catch {
            self.error = error.displayMessage
        }
    }

    private func delete() async {
        do {
            try await API.deleteTransaction(tx.id)
            ledger.changed()
            dismiss()
        } catch {
            self.error = error.displayMessage
        }
    }
}

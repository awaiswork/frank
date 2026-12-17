import SwiftUI

/// The one capture sheet: a new entry, or editing an existing one.
struct TransactionFormView: View {
    let user: UserOut
    let request: CaptureRequest

    @Environment(\.dismiss) private var dismiss
    @Environment(LedgerEvents.self) private var ledger

    @State private var kind: EntryKind = .expense
    @State private var amountText = ""
    @State private var description = ""
    @State private var date = Date()
    @State private var categoryId: String?
    @State private var accountId: String?

    @State private var categories: [CategoryOut] = []
    @State private var accounts: [AccountOut] = []
    @State private var loading = true
    @State private var busy = false
    @State private var error: String?
    @State private var confirmDelete = false
    @FocusState private var amountFocused: Bool

    private var editing: TransactionOut? {
        if case .edit(let tx) = request { return tx }
        return nil
    }

    private var amountCents: Int64? { Money.parseCents(amountText, currency: user.currency) }

    private var canSave: Bool {
        !busy && !description.trimmingCharacters(in: .whitespaces).isEmpty
            && (editing != nil || amountCents != nil)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Kind", selection: $kind) {
                        ForEach(EntryKind.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: kind) { _, _ in
                        // A category belongs to one kind; drop one that no longer fits.
                        if let id = categoryId, categories.first(where: { $0.id == id })?.kind != kind.rawValue {
                            categoryId = nil
                        }
                    }
                }

                Section {
                    if let editing {
                        // Amounts are not editable here on purpose: the server's PATCH
                        // does not yet restate `base_amount_cents`, which every report
                        // sums. Delete and re-add to change an amount.
                        LabeledContent("Amount") {
                            Text(Money.format(editing.baseAmountCents, currency: user.currency))
                                .monospacedDigit()
                        }
                    } else {
                        HStack {
                            Text(Money.mark(for: user.currency)).foregroundStyle(.secondary)
                            TextField("0,00", text: $amountText)
                                .keyboardType(.decimalPad)
                                .font(.title2.monospacedDigit())
                                .focused($amountFocused)
                        }
                    }
                    TextField(kind == .expense ? "What was it for?" : "Where did it come from?", text: $description)
                        .textInputAutocapitalization(.sentences)
                } footer: {
                    if editing != nil {
                        Text("To change the amount, delete this entry and add it again.")
                    } else if !amountText.isEmpty && amountCents == nil {
                        Text("That isn't an amount Frankly can read.").foregroundStyle(.red)
                    }
                }

                Section {
                    Picker("Category", selection: $categoryId) {
                        Text("None").tag(String?.none)
                        ForEach(categories.filter { $0.kind == kind.rawValue }) { c in
                            Text(c.name).tag(Optional(c.id))
                        }
                    }
                    if !accounts.isEmpty {
                        Picker("Account", selection: $accountId) {
                            Text("None").tag(String?.none)
                            ForEach(accounts) { a in
                                Text(a.name).tag(Optional(a.id))
                            }
                        }
                    }
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                        .environment(\.timeZone, CalendarDate.calendar(user.timezone).timeZone)
                }

                if editing != nil {
                    Section {
                        Button("Delete entry", role: .destructive) { confirmDelete = true }
                    }
                }

                Section {
                    ErrorText(message: error)
                }
                .listRowBackground(Color.clear)
            }
            .disabled(loading)
            .overlay { if loading { ProgressView() } }
            .navigationTitle(editing == nil ? "New entry" : "Edit entry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if busy {
                        ProgressView()
                    } else {
                        Button("Save") { Task { await save() } }
                            .disabled(!canSave)
                    }
                }
            }
            .confirmationDialog("Delete this entry?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { Task { await delete() } }
            }
            .task { await loadReferenceData() }
        }
        .interactiveDismissDisabled(busy)
    }

    private func loadReferenceData() async {
        defer { loading = false }
        do {
            async let cats: [CategoryOut] = APIClient.shared.get("categories")
            async let accts: AccountsOut = APIClient.shared.get("accounts")
            let (c, a) = try await (cats, accts)
            categories = c
            accounts = a.accounts.filter { $0.archivedAt == nil && $0.type != "person" }
        } catch {
            self.error = error.displayMessage
        }
        if let tx = editing {
            kind = EntryKind(rawValue: tx.kind) ?? .expense
            description = tx.description
            categoryId = tx.categoryId
            accountId = tx.accountId
            date = CalendarDate.date(from: tx.occurredOn, timezone: user.timezone) ?? Date()
        } else {
            accountId = accounts.first?.id
            amountFocused = true
        }
    }

    private func save() async {
        busy = true
        error = nil
        defer { busy = false }
        let text = description.trimmingCharacters(in: .whitespaces)
        let day = CalendarDate.string(from: date, timezone: user.timezone)
        do {
            if let tx = editing {
                let _: TransactionOut = try await APIClient.shared.patch(
                    "transactions/\(tx.id)",
                    body: TransactionEdit(
                        kind: kind, accountId: accountId, description: text,
                        occurredOn: day, categoryId: categoryId
                    )
                )
            } else {
                guard let cents = amountCents else { return }
                let _: TransactionOut = try await APIClient.shared.post(
                    "transactions",
                    body: TransactionCreate(
                        kind: kind, accountId: accountId, amountCents: cents,
                        description: text, occurredOn: day, categoryId: categoryId
                    )
                )
            }
            ledger.changed()
            dismiss()
        } catch {
            self.error = error.displayMessage
        }
    }

    private func delete() async {
        guard let tx = editing else { return }
        busy = true
        defer { busy = false }
        do {
            try await APIClient.shared.delete("transactions/\(tx.id)")
            ledger.changed()
            dismiss()
        } catch {
            self.error = error.displayMessage
        }
    }
}

/// An edit sends every field it shows, `null` included: choosing "None" for the
/// category must clear it, and an omitted key would leave the old one in place.
/// The amount is not among them (see the comment in the form).
private struct TransactionEdit: Encodable, Sendable {
    let kind: EntryKind
    let accountId: String?
    let description: String
    let occurredOn: String
    let categoryId: String?

    enum CodingKeys: String, CodingKey {
        case kind, accountId, description, occurredOn, categoryId
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        try c.encode(accountId, forKey: .accountId)
        try c.encode(description, forKey: .description)
        try c.encode(occurredOn, forKey: .occurredOn)
        try c.encode(categoryId, forKey: .categoryId)
    }
}

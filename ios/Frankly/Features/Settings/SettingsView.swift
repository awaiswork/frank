import SwiftUI

/// Settings (`pages/Settings.tsx`): money, email, AI status, categories, your data, account.
struct SettingsView: View {
    let user: UserOut

    @Environment(Session.self) private var session
    @State private var replaying = false
    @State private var endingAll = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Settings").font(.display(24)).tracking(-0.48).foregroundStyle(Color.ink)
                Text("Your money, your categories, your data — all in one place.")
                    .font(.body(14.5)).foregroundStyle(Color.muted)
            }

            Block("Money") {
                Card {
                    VStack(spacing: 20) {
                        CurrencyRow(user: user)
                        Hairline()
                        IncomeRow(user: user)
                        Hairline()
                        TimezoneRow(user: user)
                    }
                }
            }

            Block("Email") {
                Card { DigestRow(timezone: user.timezone) }
            }

            AiFeaturesBlock()

            Block("Categories") { CategoriesCard() }

            Block("Your data") {
                Card {
                    VStack(spacing: 16) {
                        ImportRow(user: user)
                        Hairline()
                        ExportRow(user: user)
                        Hairline()
                        LabeledRow(label: "Set-up walkthrough", hint: "Re-run the welcome flow any time.") {
                            Button("Replay setup") { replaying = true }.buttonStyle(.secondary)
                        }
                        Hairline()
                        FullExportRow()
                        Hairline()
                        DeleteAccountRow(email: user.email)
                    }
                }
            }

            Block("Account") {
                Card {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Signed in as").font(.body(13, .medium)).foregroundStyle(Color.muted)
                            Text(user.email).font(.body(15, .semibold)).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.middle)
                        }
                        HStack(spacing: 8) {
                            Button("Sign out") { Task { await session.logout() } }.buttonStyle(.secondary)
                            // The one to reach for after "was that me?": every session on
                            // every device, not just this one.
                            Button(endingAll ? "Signing out…" : "Sign out everywhere") {
                                endingAll = true
                                Task {
                                    do { try await session.logoutEverywhere() } catch { self.error = error.displayMessage }
                                    endingAll = false
                                }
                            }
                            .buttonStyle(.secondary)
                            .disabled(endingAll)
                        }
                    }
                }
            }

            Block("About") {
                Card {
                    VStack(spacing: 16) {
                        LabeledRow(label: "Privacy policy", hint: "What Frankly keeps, and why.") {
                            Link(destination: AppConfig.privacyPolicyURL) {
                                Image(systemName: "arrow.up.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.muted)
                            }
                            .accessibilityLabel("Open the privacy policy")
                        }
                        Hairline()
                        LabeledRow(label: "Contact support", hint: AppConfig.supportEmail) {
                            Link(destination: AppConfig.supportURL) {
                                Image(systemName: "envelope").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.muted)
                            }
                            .accessibilityLabel("Email support")
                        }
                        Hairline()
                        LabeledRow(label: "Version") {
                            Text(Bundle.main.appVersion).font(.num(14)).foregroundStyle(Color.muted)
                        }
                    }
                }
            }
        }
        .pageScroll { await session.reloadUser() }
        .fullScreenCover(isPresented: $replaying) {
            OnboardingView(user: user) { replaying = false }
                .environment(\.currency, user.currency)
        }
        .errorAlert($error)
    }
}

extension Bundle {
    var appVersion: String {
        let version = object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(version) (\(build))"
    }
}

private struct Block<Content: View>: View {
    let label: String
    @ViewBuilder var content: Content
    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(label)
            content
        }
    }
}

/// The "Save · Cancel" footer every inline editor here shares.
private struct EditActions: View {
    let busy: Bool
    var saveTitle = "Save"
    var canSave = true
    let save: () -> Void
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(busy ? "Saving…" : saveTitle, action: save).buttonStyle(.primary).disabled(busy || !canSave)
            Button("Cancel", action: cancel).buttonStyle(.ghost)
        }
    }
}

// MARK: - Money

/// The reporting currency, settable only while nothing is recorded in it. Not a display
/// preference: every stored base amount is frozen in this unit, so the row states the
/// lock rather than offering a change the server will refuse.
private struct CurrencyRow: View {
    let user: UserOut
    @Environment(Session.self) private var session
    @State private var editing = false
    @State private var value = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        if !editing {
            LabeledRow(
                label: "Currency",
                hint: user.currencyLocked
                    ? "Fixed — everything on file is already recorded in it."
                    : "Set this before you start. It cannot change once entries exist."
            ) {
                HStack(spacing: 12) {
                    Text("\(user.currency) · \(Money.convention(for: user.currency).mark)")
                        .font(.num(15, .semibold)).foregroundStyle(Color.ink)
                    if !user.currencyLocked {
                        Button("Change") { value = user.currency; editing = true }.buttonStyle(.secondary)
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("Currency").font(.body(15, .semibold)).foregroundStyle(Color.ink)
                SelectField(
                    options: Money.supportedCurrencies.map { ($0, "\($0) · \(Money.convention(for: $0).mark)") },
                    selection: $value, accessibilityLabel: "Currency"
                )
                EditActions(busy: busy, save: { Task { await save() } }, cancel: { editing = false })
                Text("Every amount is stored in this currency. Once anything is recorded there is no honest way to restate it, so this is a one-time choice.")
                    .font(.body(13)).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                ErrorText(message: error)
            }
        }
    }

    private func save() async {
        busy = true
        defer { busy = false }
        do {
            try await session.updateUser(UserUpdate(currency: value))
            editing = false
            error = nil
        } catch {
            self.error = error.displayMessage
        }
    }
}

private struct IncomeRow: View {
    let user: UserOut
    @Environment(Session.self) private var session
    @State private var editing = false
    @State private var value = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        let mark = Money.convention(for: user.currency).mark
        if !editing {
            LabeledRow(label: "Monthly income", hint: "Frankly uses this to work out what's safe to spend.") {
                HStack(spacing: 12) {
                    Text(user.monthlyIncomeCents.map { Money.format($0, currency: user.currency) } ?? "Not set")
                        .font(.num(15, .semibold)).foregroundStyle(Color.ink)
                        .accessibilityLabel(user.monthlyIncomeCents.map { Money.spoken($0, currency: user.currency) } ?? "Not set")
                    Button("Edit") {
                        value = user.monthlyIncomeCents.map { Ledger.inputString($0, currency: user.currency) } ?? ""
                        editing = true
                    }
                    .buttonStyle(.secondary)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("Monthly income").font(.body(15, .semibold)).foregroundStyle(Color.ink)
                FranklyTextField(placeholder: "3200", text: $value, keyboard: .decimalPad, numeric: true, prefix: mark)
                EditActions(busy: busy, canSave: Money.parseCents(value, currency: user.currency) != nil,
                            save: { Task { await save() } }, cancel: { editing = false })
                ErrorText(message: error)
            }
        }
    }

    private func save() async {
        guard let cents = Money.parseCents(value, currency: user.currency) else { return }
        busy = true
        defer { busy = false }
        do {
            try await session.updateUser(UserUpdate(monthlyIncomeCents: cents))
            editing = false
            error = nil
        } catch {
            self.error = "Couldn't save — try again."
        }
    }
}

/// "Today" is the user's: the daily note, streak and default month all pivot on this.
private struct TimezoneRow: View {
    let user: UserOut
    @Environment(Session.self) private var session
    @State private var editing = false
    @State private var value = ""
    @State private var busy = false
    @State private var error: String?

    private let detected = TimeZone.current.identifier

    var body: some View {
        if !editing {
            LabeledRow(
                label: "Time zone",
                // The zone is named in the hint, not beside the button: "America/Argentina/
                // Buenos_Aires" does not fit a phone's row and a truncated zone is no answer.
                hint: user.timezone.map { "\($0). Your day rolls over at midnight here." }
                    ?? "Not set — days roll over at UTC midnight. Looks like you're in \(detected)."
            ) {
                HStack(spacing: 12) {
                    Button(user.timezone != nil ? "Edit" : "Set") {
                        value = user.timezone ?? detected
                        editing = true
                    }
                    .buttonStyle(.secondary)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("Time zone").font(.body(15, .semibold)).foregroundStyle(Color.ink)
                SelectField(
                    options: TimeZone.knownTimeZoneIdentifiers.sorted().map { ($0, $0) },
                    selection: $value, accessibilityLabel: "Time zone"
                )
                if value != detected {
                    Button { value = detected } label: {
                        Text("Use \(detected), detected from this device").font(.body(13)).underline().foregroundStyle(Color.muted)
                    }
                    .buttonStyle(.tap)
                }
                EditActions(busy: busy, save: { Task { await save() } }, cancel: { editing = false })
                ErrorText(message: error)
            }
        }
    }

    private func save() async {
        busy = true
        defer { busy = false }
        do {
            try await session.updateUser(UserUpdate(timezone: value))
            editing = false
            error = nil
        } catch {
            self.error = "Couldn't save — try again."
        }
    }
}

// MARK: - Email

/// Monday is 0 on the server (`date.weekday()`); the index into this array *is* the
/// stored value, so reordering it would silently move everyone's digest.
let weekdayNames = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]

private struct DigestRow: View {
    let timezone: String?
    @State private var prefs: NotificationsOut?
    @State private var busy = false
    @State private var error: String?

    private func hourLabel(_ h: Int) -> String { String(format: "%02d:00", h) }

    var body: some View {
        let on = prefs?.weeklyDigest ?? true
        let weekday = prefs?.sendWeekday ?? 0
        let hour = prefs?.sendHour ?? 8
        VStack(alignment: .leading, spacing: 10) {
            LabeledRow(
                label: "Weekly summary",
                hint: on
                    // Named rather than implied: without a zone the server uses UTC.
                    ? "\(weekdayNames[weekday]) at \(hourLabel(hour)), \(timezone.map { "in \($0)" } ?? "UTC — set a time zone above to use your own"). Sign-in codes always come regardless."
                    : "Off. Sign-in codes always come regardless."
            ) {
                Button(busy ? "Saving…" : on ? "On" : "Off") { Task { await update(NotificationsUpdate(weeklyDigest: !on)) } }
                    .buttonStyle(.secondary)
                    .disabled(busy || prefs == nil)
                    .accessibilityValue(on ? "On" : "Off")
            }
            if on, prefs != nil {
                HStack(spacing: 10) {
                    SelectField(
                        options: weekdayNames.enumerated().map { ($0.offset, $0.element) },
                        selection: Binding(get: { weekday }, set: { send(NotificationsUpdate(sendWeekday: $0)) }),
                        accessibilityLabel: "Day the weekly summary arrives"
                    )
                    SelectField(
                        options: (0..<24).map { ($0, hourLabel($0)) },
                        selection: Binding(get: { hour }, set: { send(NotificationsUpdate(sendHour: $0)) }),
                        accessibilityLabel: "Hour the weekly summary arrives"
                    )
                }
                .disabled(busy)
            }
            ErrorText(message: error)
        }
        .task { prefs = try? await API.notifications() }
    }

    private func send(_ body: NotificationsUpdate) {
        Task { await update(body) }
    }

    private func update(_ body: NotificationsUpdate) async {
        busy = true
        defer { busy = false }
        do {
            prefs = try await API.updateNotifications(body)
            error = nil
        } catch {
            self.error = "Couldn't save — try again."
        }
    }
}

// MARK: - AI

/// Which model-backed features are live. They are the only parts that cost money to
/// run, so they are off until paid for. Shown only when at least one is on: an App Store
/// build lists no feature it cannot use (guideline 2.1), so with all three off the block
/// is absent rather than a row of "coming soon".
private struct AiFeaturesBlock: View {
    @Environment(FeaturesStore.self) private var store

    var body: some View {
        let f = store.features
        if f.aiEnabled {
            Block("Frankly's AI") {
                Card {
                    VStack(spacing: 20) {
                        row("Natural-language capture", "Type “8,40 coffee” and have Frankly fill in the rest.", f.nlCapture)
                        Hairline()
                        row("Ask Frankly", "A grounded verdict on a purchase you’re weighing.", f.advisor)
                        Hairline()
                        row("Written daily note", "Today’s check-in, written fresh each morning.", f.aiDailyNote)
                    }
                }
            }
        }
    }

    private func row(_ label: String, _ hint: String, _ on: Bool) -> some View {
        LabeledRow(label: label, hint: hint) {
            Text(on ? "On" : "Off").font(.body(13, .semibold)).foregroundStyle(on ? Color.go : Color.muted)
        }
    }
}

// MARK: - Categories

/// The category list, editable. Removing is not a no-op, so the server's counts are
/// stated before it happens; merging moves the history instead of stripping it.
private struct CategoriesCard: View {
    @Environment(LedgerEvents.self) private var ledger
    @State private var rows: [CategoryOut]?
    @State private var adding = false

    var body: some View {
        VStack(spacing: 12) {
            Card(padding: .zero) {
                VStack(spacing: 0) {
                    if let rows {
                        if rows.isEmpty {
                            Text("No categories yet.").font(.body(14)).foregroundStyle(Color.muted).padding(.horizontal, 20).padding(.vertical, 24)
                        }
                        ForEach(Array(rows.enumerated()), id: \.element.id) { i, c in
                            CategoryRow(category: c, siblings: rows) { await reload() }
                            if i < rows.count - 1 { Hairline() }
                        }
                    } else {
                        Text("Loading your categories…").font(.body(14)).foregroundStyle(Color.muted).padding(.horizontal, 20).padding(.vertical, 24)
                    }
                }
            }
            if adding {
                NewCategory { saved in
                    adding = false
                    if saved { Task { await reload() } }
                }
            } else {
                Button("Add a category") { adding = true }.buttonStyle(.secondary(fullWidth: true))
            }
        }
        .task(id: ledger.version) { await reload() }
    }

    private func reload() async {
        if let fresh = try? await API.categories() { rows = fresh }
    }
}

private struct ColorPicker: View {
    @Binding var value: String?

    var body: some View {
        HStack(spacing: 8) {
            ForEach(CategoryTone.palette, id: \.self) { hex in
                let on = value?.lowercased() == hex.lowercased()
                Button { value = hex } label: {
                    Circle()
                        .fill(Color(hex: hex) ?? .muted)
                        .frame(width: 28, height: 28)
                        .overlay(Circle().strokeBorder(on ? Color.ink : .clear, lineWidth: 2))
                }
                .buttonStyle(.tap)
                .accessibilityLabel("Colour \(hex)")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

private struct NewCategory: View {
    let done: (Bool) -> Void
    @State private var name = ""
    @State private var kind: Kind = .expense
    @State private var color: String? = CategoryTone.palette.first
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Text("New category").font(.body(15, .semibold)).foregroundStyle(Color.ink)
                FranklyTextField(placeholder: "Childcare", text: Binding(get: { name }, set: { name = String($0.prefix(40)) }))
                    .accessibilityLabel("Category name")
                HStack(spacing: 8) {
                    ForEach([Kind.expense, .income], id: \.self) { k in
                        Button { kind = k } label: {
                            Text(k.rawValue.capitalized)
                                .font(.body(13.5, .semibold))
                                .foregroundStyle(kind == k ? Color.paper : Color.ink2)
                                .padding(.horizontal, 14)
                                .frame(height: 36)
                                .background(kind == k ? Color.ink : Color.surface, in: Capsule())
                                .overlay(Capsule().strokeBorder(kind == k ? Color.ink : Color.line2))
                        }
                        .buttonStyle(.tap)
                        .accessibilityAddTraits(kind == k ? .isSelected : [])
                    }
                }
                ColorPicker(value: $color)
                EditActions(busy: busy, saveTitle: busy ? "Adding…" : "Add",
                            canSave: !name.trimmingCharacters(in: .whitespaces).isEmpty,
                            save: { Task { await save() } }, cancel: { done(false) })
                ErrorText(message: error)
            }
        }
    }

    private func save() async {
        busy = true
        defer { busy = false }
        do {
            _ = try await API.createCategory(CategoryCreate(name: name.trimmingCharacters(in: .whitespaces), kind: kind, color: color))
            done(true)
        } catch {
            self.error = error.displayMessage
        }
    }
}

private struct CategoryRow: View {
    let category: CategoryOut
    let siblings: [CategoryOut]
    let changed: () async -> Void

    enum Mode { case view, edit, remove }
    @Environment(LedgerEvents.self) private var ledger
    @State private var mode: Mode = .view
    @State private var name = ""
    @State private var color: String?
    @State private var into = ""
    @State private var busy = false
    @State private var error: String?

    private var targets: [CategoryOut] { siblings.filter { $0.id != category.id && $0.kind == category.kind } }

    var body: some View {
        Group {
            switch mode {
            case .view: viewRow
            case .edit: editRow
            case .remove: removeRow
            }
        }
        .animation(.frankly(0.25), value: mode)
    }

    private var viewRow: some View {
        let c = category
        let filed = c.transactionCount + c.budgetCount + c.recurringCount
        return HStack(spacing: 12) {
            CategoryAvatar(initial: String(c.name.prefix(1)).uppercased(), category: c.name, color: c.color, size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(c.name).font(.body(14.5, .medium)).foregroundStyle(Color.ink).lineLimit(1)
                if filed > 0 {
                    Text([
                        c.transactionCount > 0 ? "\(c.transactionCount) \(c.transactionCount == 1 ? "entry" : "entries")" : nil,
                        c.budgetCount > 0 ? "budgeted" : nil,
                    ].compactMap { $0 }.joined(separator: " · "))
                    .font(.body(12.5)).foregroundStyle(Color.muted)
                }
            }
            Spacer(minLength: 4)
            Text(c.kind.rawValue.uppercased())
                .font(.body(11.5, .semibold)).tracking(0.7).foregroundStyle(Color.muted)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Color.inset, in: Capsule())
            Menu {
                Button { name = c.name; color = c.color; mode = .edit } label: { Label("Edit", systemImage: "pencil") }
                Button(role: .destructive) { into = ""; mode = .remove } label: { Label("Remove", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.muted)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Edit or remove \(c.name)")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var editRow: some View {
        VStack(alignment: .leading, spacing: 12) {
            FranklyTextField(placeholder: "", text: Binding(get: { name }, set: { name = String($0.prefix(40)) }))
                .accessibilityLabel("Rename \(category.name)")
            ColorPicker(value: $color)
            EditActions(busy: busy, canSave: !name.trimmingCharacters(in: .whitespaces).isEmpty,
                        save: { Task { await saveEdit() } }, cancel: { mode = .view })
            ErrorText(message: error)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
    }

    private var removeRow: some View {
        let c = category
        var consequences: [String] = []
        if c.transactionCount > 0 {
            consequences.append(c.transactionCount == 1
                ? "1 entry keeps its amount and loses its category"
                : "\(c.transactionCount) entries keep their amounts and lose their category")
        }
        if c.budgetCount > 0 {
            consequences.append("\(c.budgetCount) \(c.budgetCount == 1 ? "budget is" : "budgets are") removed")
        }
        if c.recurringCount > 0 {
            consequences.append("\(c.recurringCount) recurring \(c.recurringCount == 1 ? "item loses its category" : "items lose their category")")
        }
        let target = targets.first { $0.id == into }
        let explanation = target != nil
            ? "Everything filed under \(c.name) moves to \(target!.name). Budgets for the same month are added together."
            : consequences.isEmpty
                ? "Nothing is filed under it, so nothing else changes."
                : consequences.joined(separator: ". ") + ". Nothing is deleted except the category itself."

        return VStack(alignment: .leading, spacing: 12) {
            Text("Remove \(c.name)?").font(.body(14.5, .semibold)).foregroundStyle(Color.ink)
            Text(explanation).font(.body(13.5)).lineSpacing(3).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            if !targets.isEmpty {
                Field(label: "Move everything to") {
                    SelectField(options: [("", "Nothing — just remove it")] + targets.map { ($0.id, $0.name) },
                                selection: $into, accessibilityLabel: "Move everything to")
                }
            }
            EditActions(busy: busy, saveTitle: busy ? "Removing…" : into.isEmpty ? "Remove" : "Merge",
                        save: { Task { await remove() } }, cancel: { mode = .view })
            ErrorText(message: error)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
    }

    private func saveEdit() async {
        busy = true
        defer { busy = false }
        do {
            _ = try await API.updateCategory(category.id, CategoryUpdate(name: name.trimmingCharacters(in: .whitespaces), color: color))
            await changed()
            ledger.changed()
            mode = .view
        } catch {
            self.error = error.displayMessage
        }
    }

    private func remove() async {
        busy = true
        defer { busy = false }
        do {
            try await API.deleteCategory(category.id, into: into.isEmpty ? nil : into)
            ledger.changed()
            await changed()
        } catch {
            self.error = error.displayMessage
        }
    }
}

// MARK: - Your data

private struct ImportRow: View {
    let user: UserOut
    @State private var open = false

    var body: some View {
        LabeledRow(label: "Import a statement",
                   hint: "A CSV from your bank. It's read on this phone, and you see what would be created before anything is.") {
            Button("Import CSV") { open = true }.buttonStyle(.secondary)
        }
        .sheet(isPresented: $open) {
            ImportSheet(user: user).franklySheet(detents: [.large])
        }
    }
}

/// A file ready to hand to the share sheet.
struct SharedFile: Identifiable {
    let url: URL
    var id: URL { url }

    static func write(_ data: Data, name: String) throws -> SharedFile {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return SharedFile(url: url)
    }
}

/// The system share sheet, for "Save to Files", AirDrop or mail.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// This month, all of it: the count is the server's `total` and the rows are fetched page
/// by page, so the file never stops at the first fifty while claiming to be the month.
private struct ExportRow: View {
    let user: UserOut
    @State private var total: Int?
    @State private var busy = false
    @State private var failed = false
    @State private var file: SharedFile?

    private var month: String { CalendarDate.currentMonth(user.timezone) }

    var body: some View {
        LabeledRow(
            label: "Export this month",
            hint: failed
                ? "Couldn't fetch the whole month — nothing was exported. Try again."
                : total.map { "\($0) \($0 == 1 ? "transaction" : "transactions") in \(CalendarDate.monthLabel(month))." } ?? " "
        ) {
            Button(busy ? "Preparing…" : "Export CSV") { Task { await export() } }
                .buttonStyle(.secondary)
                .disabled(busy || (total ?? 0) == 0)
        }
        .task { total = try? await API.transactions(month: month).total }
        .sheet(item: $file) { ShareSheet(items: [$0.url]) }
    }

    private func export() async {
        busy = true
        failed = false
        defer { busy = false }
        do {
            async let rows = API.allTransactions(month: month)
            async let cats = API.categories()
            let names = Dictionary(uniqueKeysWithValues: try await cats.map { ($0.id, $0.name) })
            let csv = ExportCSV.build(try await rows, categoryNames: names, currency: user.currency)
            file = try SharedFile.write(Data(csv.utf8), name: "frankly-\(month).csv")
        } catch {
            // A half-written CSV would look complete; say nothing was written instead.
            failed = true
        }
    }
}

/// The month as CSV. Amounts are the reporting-currency figure (`base_amount_cents`),
/// matching the ISO code in the header, and are written from integer cents, never a float.
enum ExportCSV {
    static func build(_ rows: [TransactionOut], categoryNames: [String: String], currency: String) -> String {
        func esc(_ v: String) -> String { "\"" + v.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        let head = ["Date", "Description", "Merchant", "Category", "Kind", "Amount (\(currency))"].joined(separator: ",")
        let lines = rows.map { t in
            [
                t.occurredOn,
                esc(t.description),
                esc(t.merchant ?? ""),
                esc(t.categoryId.flatMap { categoryNames[$0] } ?? ""),
                t.kind.rawValue,
                decimal(t.baseAmountCents),
            ].joined(separator: ",")
        }
        return ([head] + lines).joined(separator: "\n")
    }

    /// `1234` → `"12.34"`, `-5` → `"-0.05"`: exact, from the integer.
    static func decimal(_ cents: Int64) -> String {
        let sign = cents < 0 ? "-" : ""
        let m = cents.magnitude
        return "\(sign)\(m / 100).\(String(format: "%02d", Int(m % 100)))"
    }
}

/// Everything on file as one file: holding somebody's financial history is only
/// defensible if they can take it with them.
private struct FullExportRow: View {
    @State private var busy = false
    @State private var failed = false
    @State private var file: SharedFile?

    var body: some View {
        LabeledRow(
            label: "Download everything",
            hint: failed
                ? "Couldn't build the file — nothing was downloaded. Try again."
                : "Every account, transaction, budget, goal and schedule, as JSON."
        ) {
            Button(busy ? "Preparing…" : "Download") { Task { await download() } }
                .buttonStyle(.secondary)
                .disabled(busy)
        }
        .sheet(item: $file) { ShareSheet(items: [$0.url]) }
    }

    private func download() async {
        busy = true
        failed = false
        defer { busy = false }
        do {
            let data = try await API.exportEverything()
            file = try SharedFile.write(data, name: "frankly-export-\(CalendarDate.today(nil)).json")
        } catch {
            failed = true
        }
    }
}

/// Closing the account for good (App Store guideline 5.1.1(v)). Confirmed by typing the
/// address; the consequences are spelled out before the field appears, not after.
private struct DeleteAccountRow: View {
    let email: String
    @Environment(Session.self) private var session
    @State private var open = false
    @State private var typed = ""
    @State private var busy = false
    @State private var error: String?

    private var matches: Bool {
        !email.isEmpty && typed.trimmingCharacters(in: .whitespaces).lowercased() == email.lowercased()
    }

    var body: some View {
        if !open {
            LabeledRow(label: "Delete account", hint: "Removes everything, permanently. There's no undo.") {
                Button("Delete") { open = true }.buttonStyle(.secondary)
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("Delete this account?").font(.body(15, .semibold)).foregroundStyle(Color.ink)
                Text("Every transaction, account, budget, goal, asset and schedule goes with it, along with your sign-in. It cannot be undone and there is no grace period. Download everything first if you might want it.")
                    .font(.body(13.5)).lineSpacing(3).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                (Text("Type ") + Text(email).font(.body(13, .semibold)).foregroundColor(.ink2) + Text(" to confirm"))
                    .font(.body(13)).foregroundStyle(Color.muted)
                FranklyTextField(placeholder: "", text: $typed, keyboard: .emailAddress, autocap: .never)
                    .accessibilityLabel("Confirm your email address")
                HStack(spacing: 10) {
                    Button(busy ? "Deleting…" : "Delete for good") { Task { await delete() } }
                        .buttonStyle(.primary)
                        .disabled(!matches || busy)
                    Button("Cancel") { open = false; typed = "" }.buttonStyle(.ghost)
                }
                ErrorText(message: error)
            }
        }
    }

    private func delete() async {
        busy = true
        defer { busy = false }
        do {
            try await session.deleteAccount(confirmingEmail: typed.trimmingCharacters(in: .whitespaces))
        } catch {
            self.error = error.displayMessage
        }
    }
}

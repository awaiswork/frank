import SwiftUI

/// Wealth (`pages/Wealth.tsx`): what you have and what you owe. Accounts, the net-worth
/// trend, investments against what went into them, and things you own.
struct WealthView: View {
    let user: UserOut

    @Environment(LedgerEvents.self) private var ledger
    @State private var accounts: AccountsOut?
    @State private var assets: [AssetOut] = []
    @State private var worth: NetWorthOut?
    @State private var portfolio: PortfolioOut?
    @State private var adding = false
    @State private var addingAsset = false
    @State private var failed: String?

    var body: some View {
        let rows = accounts?.accounts ?? []
        // The figure people came for is everything, so it comes from the same series the
        // trend is drawn from, and the two cannot disagree.
        let total = worth?.points.last?.totalCents ?? accounts?.totalCents ?? 0

        VStack(alignment: .leading, spacing: 24) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Wealth").font(.display(24)).tracking(-0.48).foregroundStyle(Color.ink)
                    Text("What you have, and what you owe. A weekly look, not a daily one.")
                        .font(.body(14.5)).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if !rows.isEmpty && !adding {
                    Button("Add account") { adding = true }.buttonStyle(.secondary)
                }
            }

            if !rows.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: 6) {
                        SectionLabel("Total")
                        MoneyText(cents: total, tone: total < 0 ? .over : .default, size: 34)
                        if let worth, worth.points.count > 1 {
                            NetWorthTrend(data: worth).padding(.top, 8)
                        }
                        if let starts = accounts?.ledgerStartsOn {
                            // Never let the total read as covering all the history the app
                            // holds: anything before the ledger opened is spending, not balance.
                            Text("Balances count entries from \(CalendarDate.longDate(starts, timezone: user.timezone)).")
                                .font(.body(13)).foregroundStyle(Color.muted)
                        }
                    }
                }
            }

            if adding {
                AddAccount(timezone: user.timezone) { saved in
                    adding = false
                    if saved { ledger.changed() }
                }
            }

            if accounts == nil {
                if let failed { ErrorStateView(message: failed) { await load() } } else { Text("Loading your accounts…").font(.body(14)).foregroundStyle(Color.muted) }
            } else if rows.isEmpty && !adding {
                EmptyState(title: "No accounts yet", hint: "Add where your money actually sits, and Frankly can keep a running balance.")
                Button("Add your first account") { adding = true }.buttonStyle(.primary)
            }

            if let portfolio { Investments(found: portfolio) }

            if !assets.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionLabel("Things you own")
                    Card {
                        VStack(spacing: 16) {
                            ForEach(Array(assets.enumerated()), id: \.element.id) { i, a in
                                AssetRow(asset: a) { ledger.changed() }
                                if i < assets.count - 1 { Hairline() }
                            }
                        }
                    }
                }
            }

            if addingAsset {
                AddAsset(timezone: user.timezone) { saved in
                    addingAsset = false
                    if saved { ledger.changed() }
                }
            } else if !rows.isEmpty {
                Button("Add something you own") { addingAsset = true }.buttonStyle(.secondary(fullWidth: true))
            }

            ForEach(AccountGroup.allCases, id: \.self) { key in
                // A settled IOU contributes nothing, so hiding it costs no accuracy.
                let inGroup = rows.filter { AccountGroup.of($0) == key && !($0.type == .person && $0.balanceCents == 0) }
                if !inGroup.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionLabel(key.label)
                        Card {
                            VStack(spacing: 16) {
                                ForEach(Array(inGroup.enumerated()), id: \.element.id) { i, a in
                                    AccountRow(account: a, timezone: user.timezone) { ledger.changed() }
                                    if i < inGroup.count - 1 { Hairline() }
                                }
                            }
                        }
                    }
                }
            }
        }
        .pageScroll { await load() }
        .task(id: ledger.version) { await load() }
    }

    private func load() async {
        async let a = API.accounts()
        async let s = API.assets()
        async let w = API.netWorth()
        async let p = API.portfolio()
        do {
            accounts = try await a
            failed = nil
        } catch {
            failed = error.displayMessage
        }
        assets = (try? await s) ?? assets
        worth = (try? await w) ?? worth
        portfolio = (try? await p) ?? portfolio
    }
}

/// Which section an account sits in. An exhaustive switch, so a new account type stops
/// compiling until it is placed, rather than being counted in the total and shown nowhere.
/// People go by the sign of what they owe: a balance cannot go stale and a label can.
enum AccountGroup: CaseIterable {
    case liquid, owesYou, youOwe, owed

    var label: String {
        switch self {
        case .liquid: "Liquid"
        case .owesYou: "Owes you"
        case .youOwe: "You owe"
        case .owed: "Owed"
        }
    }

    static func of(_ a: AccountOut) -> AccountGroup {
        switch a.type {
        case .current, .savings, .cash: .liquid
        case .liability: .owed
        case .person: a.balanceCents < 0 ? .youOwe : .owesYou
        }
    }
}

// MARK: - Trend

/// Net worth as a line. The stretch before `complete_from` is dashed and faint: an asset
/// valued for the first time in June contributes nothing to May, so the step at June is
/// Frankly being told about something, not anyone getting richer. The caption measures
/// from the comparable point for the same reason.
struct NetWorthTrend: View {
    let data: NetWorthOut
    @Environment(\.currency) private var currency

    private var cut: Int {
        guard let from = data.completeFrom else { return 0 }
        let first = data.points.firstIndex { $0.on >= from }
        return first ?? data.points.count - 1
    }

    var body: some View {
        let points = data.points
        let last = points[points.count - 1]
        let from = points[cut]
        let change = last.totalCents - from.totalCents
        let comparable = points.count - cut
        let fromLabel = CalendarDate.monthLabel(String(from.on.prefix(7)))

        VStack(alignment: .leading, spacing: 8) {
            Canvas { ctx, size in
                let values = points.map { Double($0.totalCents) }
                let lo = values.min() ?? 0, hi = values.max() ?? 0
                let span = hi - lo == 0 ? 1 : hi - lo
                let xy: [CGPoint] = values.enumerated().map { i, v in
                    CGPoint(x: points.count == 1 ? size.width / 2 : CGFloat(i) / CGFloat(points.count - 1) * size.width,
                            y: size.height - CGFloat((v - lo) / span) * (size.height - 8) - 4)
                }
                func path(_ a: Int, _ b: Int) -> Path {
                    Path { p in
                        p.move(to: xy[a])
                        for i in (a + 1)...max(a + 1, b) where i < xy.count { p.addLine(to: xy[i]) }
                    }
                }
                if cut > 0 {
                    ctx.stroke(path(0, cut), with: .color(.faint), style: StrokeStyle(lineWidth: 1.5, dash: [3, 4]))
                }
                if cut < xy.count - 1 {
                    ctx.stroke(path(cut, xy.count - 1), with: .color(.ink2), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                let end = xy[xy.count - 1]
                ctx.fill(Path(ellipseIn: CGRect(x: end.x - 2.5, y: end.y - 2.5, width: 5, height: 5)), with: .color(.ink))
            }
            .frame(height: 64)
            .accessibilityElement()
            .accessibilityLabel("Net worth over the last \(points.count) months, now \(Money.format(last.totalCents, currency: currency))")

            VStack(alignment: .leading, spacing: 2) {
                Text(comparable < 2 ? "Not enough history to compare yet"
                     : change == 0 ? "Flat since \(fromLabel)"
                     : "\(change > 0 ? "Up" : "Down") \(Money.format(abs(change), currency: currency)) since \(fromLabel)")
                    .foregroundStyle(Color.muted)
                if cut > 0 {
                    Text("Dashed: before everything here was on file").foregroundStyle(Color.faint)
                }
            }
            .font(.body(12.5))
        }
    }
}

// MARK: - Investments

/// What everything is worth against what went into it. Every gain here is on paper: it
/// is not income and never reaches safe-to-spend, and the copy says so.
private struct Investments: View {
    let found: PortfolioOut
    @Environment(\.currency) private var currency

    var body: some View {
        let withMoneyIn = found.positions.filter { $0.contributedCents > 0 || $0.withdrawnCents > 0 }
        if !withMoneyIn.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel("How they're doing")
                Card {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .bottom) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Put in").font(.body(12.5)).foregroundStyle(Color.muted)
                                MoneyText(cents: found.basisCents, size: 19).lineLimit(1).minimumScaleFactor(0.7)
                            }
                            Spacer()
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Worth now").font(.body(12.5)).foregroundStyle(Color.muted)
                                MoneyText(cents: found.valueCents, size: 19).lineLimit(1).minimumScaleFactor(0.7)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text("On paper").font(.body(12.5)).foregroundStyle(Color.muted)
                                Gain(cents: found.gainCents, fraction: found.returnFraction, big: true)
                            }
                        }
                        if found.unvalued > 0 {
                            let one = found.unvalued == 1
                            Text("\(found.unvalued) \(one ? "holding has" : "holdings have") no value yet, so \(one ? "it is" : "they are") left out of these totals rather than counted at what \(one ? "it" : "they") cost.")
                                .font(.body(12.5)).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(withMoneyIn, id: \.assetId) { p in
                            Hairline()
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.name).font(.body(14.5, .medium)).foregroundStyle(Color.ink).lineLimit(1)
                                    Text(Money.format(p.basisCents, currency: currency) + " in"
                                         + (p.valueCents.map { " · " + Money.format($0, currency: currency) + " now" } ?? ""))
                                        .font(.num(12.5)).foregroundStyle(Color.muted).lineLimit(1)
                                }
                                Spacer(minLength: 8)
                                if p.valueCents == nil {
                                    Text("Not valued yet").font(.body(13)).foregroundStyle(Color.muted)
                                } else {
                                    Gain(cents: p.gainCents, fraction: p.returnFraction)
                                }
                            }
                        }
                        Text("On paper only. A gain here isn't income and doesn't change what's safe to spend — it becomes real money when you sell, and that goes in as income against the account it lands in. \(currency) throughout.")
                            .font(.body(12)).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

/// A gain or loss, with its percentage only when there is something for it to be a
/// percentage of. Unknown, not zero, when never valued.
private struct Gain: View {
    let cents: Int64?
    let fraction: Double?
    var big = false

    var body: some View {
        if let cents {
            let tone: MoneyText.Tone = cents > 0 ? .go : cents < 0 ? .over : .muted
            let pct = fraction.map { ($0 > 0 ? "+" : "") + String(format: "%.1f%%", $0 * 100) }
            if big {
                VStack(alignment: .trailing, spacing: 1) {
                    MoneyText(cents: cents, signed: true, tone: tone, size: 19).lineLimit(1).minimumScaleFactor(0.7)
                    if let pct { Text(pct).font(.num(12.5)).foregroundStyle(Color.muted) }
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    MoneyText(cents: cents, signed: true, tone: tone, size: 14)
                    if let pct { Text(pct).font(.num(12.5)).foregroundStyle(Color.muted) }
                }
            }
        } else {
            Text("Unknown").font(.body(13)).foregroundStyle(Color.muted)
        }
    }
}

// MARK: - Accounts

private struct AccountRow: View {
    let account: AccountOut
    let timezone: String?
    let changed: () -> Void
    @Environment(\.currency) private var currency
    @State private var open = false
    @State private var reconciling = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { withAnimation(.frankly(0.25)) { open.toggle() } } label: {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(account.name).font(.body(15, .semibold)).foregroundStyle(Color.ink).lineLimit(1)
                        Text(account.entryCount == 0 ? "No entries yet" : "\(account.entryCount) \(account.entryCount == 1 ? "entry" : "entries")")
                            .font(.body(13)).foregroundStyle(Color.muted)
                    }
                    Spacer(minLength: 8)
                    MoneyText(cents: account.balanceCents, tone: account.balanceCents < 0 ? .over : .default, size: 16)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if open {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Opened \(CalendarDate.longDate(account.openedOn, timezone: timezone)) at \(Money.format(account.openingBalanceCents, currency: currency))")
                        .font(.body(13)).foregroundStyle(Color.muted)
                    HStack(spacing: 4) {
                        Spacer()
                        Button("Reconcile") { withAnimation(.frankly(0.25)) { reconciling.toggle() } }.buttonStyle(.ghost)
                        if account.entryCount == 0 {
                            Button("Delete") { run { try await API.deleteAccount(account.id) } }.buttonStyle(.ghost)
                        } else {
                            Button("Archive") { run { try await API.archiveAccount(account.id) } }.buttonStyle(.ghost)
                        }
                    }
                }
            }
            if open && reconciling {
                Reconcile(account: account) { saved in
                    reconciling = false
                    if saved { changed() }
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

/// Reconcile against what the bank says, asking *what the difference was*: a correction
/// counts as nothing, money that really moved counts. The choice starts unset, because no
/// default is right more often than asking, and a correction by default would quietly
/// agree you hadn't spent a payment you forgot to log.
private struct Reconcile: View {
    let account: AccountOut
    let done: (Bool) -> Void
    @Environment(\.currency) private var currency
    @State private var value = ""
    @State private var treatment: ReconcileTreatment?
    @State private var categoryId = ""
    @State private var categories: [CategoryOut] = []
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        let signed = Ledger.parseSigned(value, currency: currency)
        let delta = signed.map { $0 - account.balanceCents }
        let matches = delta == 0
        let expenseCats = categories.filter { $0.kind == .expense }

        InsetPanel {
            VStack(alignment: .leading, spacing: 12) {
                Field(label: "What does the bank actually say?") {
                    FranklyTextField(placeholder: "", text: $value, keyboard: .numbersAndPunctuation, numeric: true)
                }
                if let delta, !matches {
                    VStack(alignment: .leading, spacing: 8) {
                        (Text("That's ") + Text("\(Money.format(abs(delta), currency: currency)) \(delta > 0 ? "more" : "less")").font(.body(13.5, .semibold))
                         + Text(" than Frankly has. What happened?"))
                            .font(.body(13.5)).foregroundStyle(Color.ink)
                        // Two buttons rather than a menu: the difference is between counting
                        // and not counting, which a dropdown makes look like formatting.
                        Choice(active: treatment == .real,
                               title: delta > 0 ? "Money came in" : "I spent it",
                               hint: delta > 0 ? "Interest, a refund, something I never logged. Counts as income."
                                   : "A payment I forgot to log. Counts as spending, so the month isn't short.") { treatment = .real }
                        Choice(active: treatment == .correction,
                               title: "Frankly was wrong",
                               hint: "A typo or a double entry. Fixes the balance and counts as nothing.") { treatment = .correction }
                    }
                    if treatment == .real && delta < 0 && !expenseCats.isEmpty {
                        Field(label: "Where did it go? (optional)") {
                            SelectField(options: [("", "Leave it uncategorised")] + expenseCats.map { ($0.id, $0.name) },
                                        selection: $categoryId, accessibilityLabel: "Category")
                        }
                    }
                } else {
                    Text("No correction needed — that matches.").font(.body(13)).foregroundStyle(Color.muted)
                }
                HStack(spacing: 10) {
                    Button(busy ? "Saving…" : "Save") { Task { await submit(signed: signed, delta: delta) } }
                        .buttonStyle(.primary)
                        .disabled(signed == nil || matches || treatment == nil || busy)
                    Button("Cancel") { done(false) }.buttonStyle(.ghost)
                }
                ErrorText(message: error)
            }
        }
        .onAppear { value = Ledger.inputString(account.balanceCents, currency: currency) }
        .task { categories = (try? await API.categories()) ?? [] }
    }

    private func submit(signed: Int64?, delta: Int64?) async {
        guard let signed, let treatment else { return }
        busy = true
        defer { busy = false }
        do {
            try await API.reconcile(account.id, ReconcileIn(
                actualBalanceCents: signed,
                treatment: treatment,
                categoryId: treatment == .real && (delta ?? 0) < 0 && !categoryId.isEmpty ? categoryId : nil
            ))
            done(true)
        } catch {
            self.error = "Couldn't save — try again."
        }
    }
}

/// One of a small set of exclusive answers, with its consequence spelled out.
private struct Choice: View {
    let active: Bool
    let title: String
    let hint: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body(13.5, .semibold)).foregroundStyle(Color.ink)
                Text(hint).font(.body(12)).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(active ? Color.surface : Color.surface.opacity(0.5), in: RoundedRectangle(cornerRadius: Radius.input, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.input, style: .continuous).strokeBorder(active ? Color.ink : Color.line2))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// Pill choices, ink when chosen (account type, asset kind, contribution direction).
private struct PillChoices<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var selection: Value

    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(options, id: \.0) { value, label in
                let on = selection == value
                Button { selection = value } label: {
                    Text(label)
                        .font(.body(13, .medium))
                        .foregroundStyle(on ? Color.paper : Color.ink2)
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .background(on ? Color.ink : Color.surface, in: Capsule())
                        .overlay(Capsule().strokeBorder(on ? Color.clear : Color.line2))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

private struct AddAccount: View {
    let timezone: String?
    let done: (Bool) -> Void
    @Environment(\.currency) private var currency
    @State private var name = ""
    @State private var type: AccountType = .current
    @State private var opening = ""
    @State private var openedOn = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 16) {
                Field(label: "Name") { FranklyTextField(placeholder: "Everyday", text: $name, autocap: .words) }
                Field(label: "Type") {
                    PillChoices(options: [(AccountType.current, "Current"), (.savings, "Savings"), (.cash, "Cash"), (.liability, "Owed")],
                                selection: $type)
                }
                Field(label: "Balance today") {
                    FranklyTextField(placeholder: "0", text: $opening, keyboard: .numbersAndPunctuation, numeric: true)
                }
                Field(label: "As of") { DateField(iso: $openedOn, timezone: timezone) }
                // Where the balance starts counting from.
                Text("Frankly counts entries from this date on. Anything logged earlier still counts as spending, but not toward this balance.")
                    .font(.body(13)).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button(busy ? "Adding…" : "Add account") { Task { await submit() } }
                        .buttonStyle(.primary)
                        .disabled(busy || name.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("Cancel") { done(false) }.buttonStyle(.ghost)
                }
                ErrorText(message: error)
            }
        }
        .onAppear { if openedOn.isEmpty { openedOn = CalendarDate.today(timezone) } }
    }

    private func submit() async {
        busy = true
        defer { busy = false }
        do {
            // Signed: an overdraft or a card legitimately opens negative.
            let cents = opening.trimmingCharacters(in: .whitespaces).isEmpty ? 0 : Ledger.parseSigned(opening, currency: currency)
            guard let cents else { error = "Enter a balance, like 250 or -80."; return }
            _ = try await API.createAccount(AccountCreate(name: name.trimmingCharacters(in: .whitespaces), type: type,
                                                          openingBalanceCents: cents, openedOn: openedOn))
            done(true)
        } catch {
            self.error = "Couldn't add that — you may already have an account with this name."
        }
    }
}

// MARK: - Assets

private struct AssetRow: View {
    let asset: AssetOut
    let changed: () -> Void
    @Environment(\.currency) private var currency
    @State private var editing = false
    @State private var moving = false
    @State private var amount = ""
    @State private var busy = false
    @State private var error: String?

    /// Beyond this a stated value has stopped describing anything much.
    private let staleDays = 90

    var body: some View {
        let stale = (asset.daysSinceValued ?? 0) > staleDays
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(asset.name).font(.body(15, .semibold)).foregroundStyle(Color.ink).lineLimit(1)
                    // Nothing updates a stated value on its own, so its age is shown.
                    Text(asset.lastValuedOn == nil ? "never valued"
                         : asset.daysSinceValued == 0 ? "valued today" : "valued \(asset.daysSinceValued ?? 0) days ago")
                        .font(.body(13)).foregroundStyle(stale ? Color.over : Color.muted)
                }
                Spacer(minLength: 8)
                MoneyText(cents: asset.valueCents ?? 0, tone: stale ? .muted : .default, size: 16)
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Revalue") { moving = false; withAnimation(.frankly(0.25)) { editing.toggle() } }.buttonStyle(.secondary)
                Button("Money in/out") { editing = false; withAnimation(.frankly(0.25)) { moving.toggle() } }.buttonStyle(.ghost)
            }
            if editing {
                InsetPanel {
                    VStack(alignment: .leading, spacing: 10) {
                        Field(label: "What's it worth now?") {
                            FranklyTextField(placeholder: Ledger.inputString(asset.valueCents ?? 0, currency: currency), text: $amount,
                                             keyboard: .numbersAndPunctuation, numeric: true)
                        }
                        HStack(spacing: 6) {
                            Button(busy ? "Saving…" : "Save") { Task { await revalue() } }.buttonStyle(.primary).disabled(busy)
                            Button("Sold it") { Task { await archive() } }.buttonStyle(.ghost)
                            Button("Cancel") { editing = false }.buttonStyle(.ghost)
                        }
                    }
                }
            }
            if moving {
                MoveMoney(asset: asset) { saved in
                    moving = false
                    if saved { changed() }
                }
            }
            ErrorText(message: error)
        }
    }

    private func revalue() async {
        guard let cents = Ledger.parseSigned(amount, currency: currency) else { error = "Enter a value."; return }
        busy = true
        defer { busy = false }
        do {
            try await API.value(asset: asset.id, cents: cents)
            editing = false
            amount = ""
            changed()
        } catch {
            self.error = error.displayMessage
        }
    }

    private func archive() async {
        do {
            try await API.archiveAsset(asset.id)
            changed()
        } catch {
            self.error = error.displayMessage
        }
    }
}

/// Cost basis: what an asset cost, against what it is worth. It moves no balance and
/// reaches no spending figure, which is what makes double-counting impossible, and the
/// copy says so, because a screen that takes an amount is assumed to have moved it.
private struct MoveMoney: View {
    let asset: AssetOut
    let done: (Bool) -> Void
    @Environment(\.currency) private var currency
    @State private var kind: AssetFlow = .contribution
    @State private var amount = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        let cents = Money.parseCents(amount, currency: currency)
        InsetPanel {
            VStack(alignment: .leading, spacing: 10) {
                PillChoices(options: [(AssetFlow.contribution, "Put in"), (.withdrawal, "Took out")], selection: $kind)
                Field(label: kind == .contribution ? "How much went in?" : "How much came out?") {
                    FranklyTextField(placeholder: "", text: $amount, keyboard: .decimalPad, numeric: true)
                }
                Text("This records what \(asset.name) has cost you, so Frankly can tell a gain from a value. It doesn't move an account balance or count as spending — log the money leaving your account separately, the way you normally would.")
                    .font(.body(12)).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button(busy ? "Saving…" : "Save") { Task { await submit(cents) } }.buttonStyle(.primary).disabled(cents == nil || busy)
                    Button("Cancel") { done(false) }.buttonStyle(.ghost)
                }
                ErrorText(message: error)
            }
        }
    }

    private func submit(_ cents: Int64?) async {
        guard let cents else { return }
        busy = true
        defer { busy = false }
        do {
            try await API.addContribution(asset: asset.id, AssetContributionIn(kind: kind, amountCents: cents))
            done(true)
        } catch {
            self.error = "Couldn't save — try again."
        }
    }
}

private struct AddAsset: View {
    let timezone: String?
    let done: (Bool) -> Void
    @Environment(\.currency) private var currency
    @State private var name = ""
    @State private var group: AssetGroup = .physical
    @State private var amount = ""
    @State private var valuedOn = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        let cents = Money.parseCents(amount, currency: currency)
        Card {
            VStack(alignment: .leading, spacing: 16) {
                Field(label: "What is it?") { FranklyTextField(placeholder: "Car", text: $name) }
                Field(label: "Kind") { PillChoices(options: [(AssetGroup.physical, "Physical"), (.investment, "Investment")], selection: $group) }
                Field(label: "What's it worth?") { FranklyTextField(placeholder: "8000", text: $amount, keyboard: .decimalPad, numeric: true) }
                Field(label: "As of") { DateField(iso: $valuedOn, timezone: timezone) }
                // Backdating is the useful case: it gives the trend a past.
                Text("Frankly counts this from the date you give it. Put in an older date and the trend fills in behind you.")
                    .font(.body(13)).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button(busy ? "Adding…" : "Add it") { Task { await submit(cents) } }
                        .buttonStyle(.primary)
                        .disabled(busy || name.trimmingCharacters(in: .whitespaces).isEmpty || cents == nil)
                    Button("Cancel") { done(false) }.buttonStyle(.ghost)
                }
                ErrorText(message: error)
            }
        }
        .onAppear { if valuedOn.isEmpty { valuedOn = CalendarDate.today(timezone) } }
    }

    private func submit(_ cents: Int64?) async {
        guard let cents else { return }
        busy = true
        defer { busy = false }
        do {
            try await API.createAsset(AssetCreate(name: name.trimmingCharacters(in: .whitespaces), group: group, valueCents: cents, valuedOn: valuedOn))
            done(true)
        } catch {
            self.error = "Couldn't add that — you may already have something with this name."
        }
    }
}

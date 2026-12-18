import Foundation

/// Pure rules ported from the web client's `lib/` folder. No SwiftUI, so every one of
/// them is unit-tested directly (`FranklyTests/LedgerTests.swift`).
enum Ledger {
    /// Rank categories of one kind by how often they were actually used, so the chips
    /// tapped most sit first (`rankCategories`). Ties keep the server's order: chips
    /// must not reshuffle between renders, or muscle memory stops working. Unused
    /// categories still appear, after the used ones.
    static func rankCategories(_ categories: [CategoryOut], transactions: [TransactionOut], kind: Kind) -> [CategoryOut] {
        var uses: [String: Int] = [:]
        for t in transactions where t.kind.rawValue == kind.rawValue {
            if let id = t.categoryId { uses[id, default: 0] += 1 }
        }
        return categories.enumerated()
            .filter { $0.element.kind == kind }
            .sorted { a, b in
                let na = uses[a.element.id] ?? 0
                let nb = uses[b.element.id] ?? 0
                return na != nb ? na > nb : a.offset < b.offset
            }
            .map(\.element)
    }

    /// The category this label was filed under last time, if there is a clear answer
    /// (`suggestCategory`). Exact match first; then a *unique* prefix among labels seen
    /// more than once; never below three characters. Only ever a default: the caller
    /// must let it be overridden and stop applying it once the user picks.
    static func suggestCategory(_ label: String, suggestions: [LabelSuggestion], available: [CategoryOut]) -> String? {
        let key = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard key.count >= 3 else { return nil }
        let ids = Set(available.map(\.id))
        let usable = suggestions.filter { ids.contains($0.categoryId) }
        if let exact = usable.first(where: { $0.label == key }) { return exact.categoryId }
        let prefixed = usable.filter { $0.uses > 1 && $0.label.hasPrefix(key) }
        return prefixed.count == 1 ? prefixed[0].categoryId : nil
    }

    /// Signed total for a day: income up, spending down, moves and corrections neutral.
    /// Sums `baseAmountCents`, as every server aggregate does: a foreign amount here would
    /// put dollars into a euro total.
    static func dayNet(_ items: [TransactionOut]) -> Int64 {
        items.reduce(0) { $0 + $1.kind.netSign * $1.baseAmountCents }
    }

    /// The figure a row shows, and how: a transfer or correction is neither a gain nor a
    /// loss (no sign, muted); income and refunds come back in (signed, green); spending
    /// goes out (negative).
    static func rowAmount(_ t: TransactionOut) -> (cents: Int64, signed: Bool, tone: RowTone) {
        switch t.kind {
        case .transfer, .adjustmentUp, .adjustmentDown: (t.amountCents, false, .muted)
        case .income, .refund: (t.baseAmountCents, true, .go)
        case .expense: (-t.baseAmountCents, false, .plain)
        }
    }

    enum RowTone { case plain, go, muted }

    /// A starting limit for a category during onboarding (`suggestEuros`): a share of
    /// income by what the name suggests, rounded to 5 whole units, at least 10, or 100
    /// with no income. Whole units, as typed into the field.
    static func suggestLimit(name: String, incomeCents: Int64) -> Int64 {
        let n = name.lowercased()
        let percent: Int64 =
            n.contains("rent") || n.contains("bill") || n.contains("housing") ? 30
            : n.contains("grocer") ? 12
            : n.contains("eat") || n.contains("dining") || n.contains("restaurant") ? 8
            : n.contains("transport") || n.contains("car") || n.contains("fuel") ? 7
            : n.contains("saving") ? 10
            : n.contains("shop") ? 8
            : n.contains("health") ? 5
            : 6
        // Whole units of income × percent, rounded half-up, in integers throughout.
        let units = incomeCents > 0 ? (incomeCents * percent + 5_000) / 10_000 : 100
        let rounded = ((units + 2) / 5) * 5
        return max(rounded, 10)
    }

    /// Cents back into what someone would type: `12`, or `12,50` in the currency's own
    /// decimal. For prefilling a field, never for display.
    static func inputString(_ cents: Int64, currency: String) -> String {
        let abs = cents.magnitude
        let whole = abs / 100
        let frac = abs % 100
        let sign = cents < 0 ? "-" : ""
        if frac == 0 { return "\(sign)\(whole)" }
        let decimal = Money.convention(for: currency).decimal
        return "\(sign)\(whole)\(decimal)\(frac < 10 ? "0" : "")\(frac)"
    }

    /// A signed amount someone typed ("-40", "−12,50"), for balances that can be negative.
    static func parseSigned(_ input: String, currency: String) -> Int64? {
        let trimmed = input.trimmingCharacters(in: .whitespaces)
        let negative = trimmed.hasPrefix("-") || trimmed.hasPrefix(Money.minus)
        let body = negative ? String(trimmed.dropFirst()) : trimmed
        if body.trimmingCharacters(in: .whitespaces) == "0" { return 0 }
        guard let cents = Money.parseCents(body, currency: currency) else { return nil }
        return negative ? -cents : cents
    }

    /// "Netflix" from "netflix", the way the web title-cases a detected label.
    static func titleCase(_ s: String) -> String {
        s.split(separator: " ", omittingEmptySubsequences: false)
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }
}

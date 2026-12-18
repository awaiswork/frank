import Foundation

/// Reading a bank statement, on the phone (`lib/csv.ts`). Parsed here rather than on the
/// server so the rows someone decides not to import never leave the device; only the
/// confirmed, structured rows are sent. Hand-rolled because it is RFC 4180 minus what
/// banks don't emit, and a dependency is a poor trade for the most sensitive file the app
/// touches.
enum StatementCSV {
    /// Worth guessing between; semicolons are the norm across most of Europe.
    static let delimiters: [Character] = [",", ";", "\t"]

    /// Guess the delimiter from the header line, counting only outside quotes. Ties go to
    /// the earlier entry, so the comma wins.
    static func sniffDelimiter(_ text: String) -> Character {
        let firstLine = text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" }).first.map(String.init) ?? text
        var best = delimiters[0]
        var bestCount = -1
        for d in delimiters {
            var count = 0
            var quoted = false
            for ch in firstLine {
                if ch == "\"" { quoted.toggle() } else if ch == d && !quoted { count += 1 }
            }
            if count > bestCount {
                bestCount = count
                best = d
            }
        }
        return best
    }

    /// Rows of raw cells. Quoted fields, embedded delimiters and newlines, doubled quotes,
    /// CRLF, a BOM, and a trailing newline. A row of only empty cells is a blank line.
    static func parse(_ text: String, delimiter: Character? = nil) -> [[String]] {
        let d = delimiter ?? sniffDelimiter(text)
        // Swift treats "\r\n" as one Character; walk unicode scalars so CR and LF are
        // seen separately, exactly as the web parser does.
        var scalars = Array(text.unicodeScalars)
        if scalars.first == "\u{FEFF}" { scalars.removeFirst() }
        let delim = d.unicodeScalars.first!

        var rows: [[String]] = []
        var row: [String] = []
        var field = String.UnicodeScalarView()
        var quoted = false
        var touched = false

        func endField() {
            row.append(String(field))
            field = String.UnicodeScalarView()
            touched = true
        }
        func endRow() {
            endField()
            if row.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) { rows.append(row) }
            row = []
            touched = false
        }

        var i = 0
        while i < scalars.count {
            let c = scalars[i]
            if quoted {
                if c == "\"" {
                    if i + 1 < scalars.count && scalars[i + 1] == "\"" {
                        field.append("\"")
                        i += 1
                    } else {
                        quoted = false
                    }
                } else {
                    field.append(c)
                }
            } else if c == "\"" {
                quoted = true
            } else if c == delim {
                endField()
            } else if c == "\r" {
                // CRLF: the \n does the work.
            } else if c == "\n" {
                endRow()
            } else {
                field.append(c)
            }
            i += 1
        }
        if touched || !field.isEmpty || !row.isEmpty { endRow() }
        return rows
    }

    enum Role: String, CaseIterable, Sendable {
        case ignore, date, description, amount, debit, credit
        var label: String { self == .ignore ? "Don't use" : rawValue.capitalized }
    }

    private static let hints: [(Role, [String])] = [
        (.date, ["date", "datum", "fecha", "posted", "transaction date", "value date"]),
        (.debit, ["debit", "paid out", "money out", "withdrawal", "soll"]),
        (.credit, ["credit", "paid in", "money in", "deposit", "haben"]),
        (.amount, ["amount", "betrag", "importe", "value", "montant"]),
        (.description, ["description", "details", "narrative", "reference", "payee", "merchant", "memo"]),
    ]

    /// A first guess from the header, each role claimed once. Only a starting point:
    /// the user confirms the mapping before anything is read.
    static func guessColumns(_ header: [String]) -> [Role] {
        var used = Set<Role>()
        return header.map { raw in
            let name = raw.trimmingCharacters(in: .whitespaces).lowercased()
            for (role, words) in hints where !used.contains(role) {
                if words.contains(where: { name.contains($0) }) {
                    used.insert(role)
                    return role
                }
            }
            return .ignore
        }
    }

    /// A statement amount to signed integer cents. Unlike `Money.parseCents` the sign is
    /// kept, because on a statement the sign *is* the direction. Never through a float.
    static func parseAmount(_ input: String) -> Int64? {
        var text = input.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return nil }
        var negative = false
        if text.hasPrefix("("), text.hasSuffix(")"), text.count >= 2 {
            negative = true
            text = String(text.dropFirst().dropLast())
        }
        text = String(text.filter { $0.isASCII && ($0.isNumber || $0 == "." || $0 == "," || $0 == "+" || $0 == "-") })
        if text.hasPrefix("-") || text.hasSuffix("-") { negative = true }
        text.removeAll { $0 == "+" || $0 == "-" }
        if text.isEmpty { return nil }

        // With both separators the later is the decimal; with one, three trailing digits
        // (or more than one occurrence) means grouping.
        let chars = Array(text)
        let lastDot = chars.lastIndex(of: ".")
        let lastComma = chars.lastIndex(of: ",")
        var decimalAt: Int?
        if let a = lastDot, let b = lastComma {
            decimalAt = max(a, b)
        } else if let at = lastDot ?? lastComma {
            let occurrences = chars.filter { $0 == chars[at] }.count
            if occurrences == 1 && chars.count - at - 1 != 3 { decimalAt = at }
        }
        let whole = (decimalAt.map { String(chars[..<$0]) } ?? text).filter { $0 != "." && $0 != "," }
        let frac = decimalAt.map { String(chars[($0 + 1)...]) } ?? ""
        guard whole.allSatisfy(\.isNumber), frac.allSatisfy(\.isNumber) else { return nil }
        if whole.isEmpty && frac.isEmpty { return nil }
        guard whole.count <= 15, let units = Int64(whole.isEmpty ? "0" : whole) else { return nil }

        // Cents from the first two decimals, rounded half up on the third.
        let padded = Array((frac + "000").prefix(3))
        var cents = units * 100 + Int64(String(padded[0...1]))!
        if padded[2] >= "5" { cents += 1 }
        return negative ? -cents : cents
    }

    /// A statement date to `YYYY-MM-DD`. `dayFirst` is the caller's, never a guess,
    /// unless one part is over 12 and settles it. ISO input ignores the flag.
    static func parseDate(_ input: String, dayFirst: Bool = true) -> String? {
        let text = input.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return nil }
        if let m = text.firstMatch(of: /^(\d{4})-(\d{1,2})-(\d{1,2})/) {
            return ymd(Int(m.1)!, Int(m.2)!, Int(m.3)!)
        }
        if let m = text.firstMatch(of: /^(\d{1,2})[\/.\-](\d{1,2})[\/.\-](\d{2,4})/) {
            let a = Int(m.1)!, b = Int(m.2)!
            var year = Int(m.3)!
            if year < 100 { year += year < 70 ? 2000 : 1900 }
            let dayIsFirst = a > 12 ? true : b > 12 ? false : dayFirst
            return dayIsFirst ? ymd(year, b, a) : ymd(year, a, b)
        }
        return nil
    }

    private static func ymd(_ year: Int, _ month: Int, _ day: Int) -> String? {
        guard (1...12).contains(month), (1...31).contains(day) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        // Round-tripped so 31 February is rejected rather than stored.
        guard let date = cal.date(from: DateComponents(year: year, month: month, day: day)),
              cal.component(.month, from: date) == month, cal.component(.day, from: date) == day
        else { return nil }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    struct Row: Equatable, Sendable {
        let occurredOn: String
        /// Always positive; the direction is in `kind`.
        let amountCents: Int64
        let description: String
        let kind: Kind
    }

    struct Rejected: Equatable, Sendable {
        let line: Int
        let cells: [String]
        let reason: String
    }

    /// Cells to importable rows, and the lines that could not be read — returned, never
    /// dropped, so a short ledger always says why.
    static func buildRows(_ rows: [[String]], roles: [Role], dayFirst: Bool = true, positiveIsSpend: Bool = false)
        -> (rows: [Row], rejected: [Rejected]) {
        func at(_ role: Role) -> Int? { roles.firstIndex(of: role) }
        func cell(_ cells: [String], _ i: Int?) -> String { i.flatMap { $0 < cells.count ? cells[$0] : nil } ?? "" }
        let dateAt = at(.date), descriptionAt = at(.description), amountAt = at(.amount)
        let debitAt = at(.debit), creditAt = at(.credit)

        var out: [Row] = []
        var rejected: [Rejected] = []
        for (index, cells) in rows.enumerated() {
            let line = index + 1
            guard dateAt != nil, let occurredOn = parseDate(cell(cells, dateAt), dayFirst: dayFirst) else {
                rejected.append(Rejected(line: line, cells: cells, reason: "No date"))
                continue
            }
            var signed: Int64?
            if debitAt != nil || creditAt != nil {
                // The column says which way it goes; any sign written inside is ignored.
                let debit = debitAt != nil ? parseAmount(cell(cells, debitAt)) : nil
                let credit = creditAt != nil ? parseAmount(cell(cells, creditAt)) : nil
                if let debit, debit != 0 { signed = -abs(debit) } else if let credit, credit != 0 { signed = abs(credit) }
            } else if amountAt != nil {
                signed = parseAmount(cell(cells, amountAt)).map { positiveIsSpend ? -$0 : $0 }
            }
            guard let value = signed else {
                rejected.append(Rejected(line: line, cells: cells, reason: "No amount"))
                continue
            }
            if value == 0 {
                rejected.append(Rejected(line: line, cells: cells, reason: "Zero amount"))
                continue
            }
            let description = cell(cells, descriptionAt).trimmingCharacters(in: .whitespaces)
            out.append(Row(
                occurredOn: occurredOn,
                amountCents: abs(value),
                // Truncated, not rejected: a long narrative is no reason to lose the row.
                description: description.isEmpty ? "Imported" : String(description.prefix(500)),
                kind: value < 0 ? .expense : .income
            ))
        }
        return (out, rejected)
    }
}

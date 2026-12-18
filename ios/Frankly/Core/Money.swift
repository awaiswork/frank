import Foundation

/// Money helpers: a port of `frontend/src/lib/money.ts`.
///
/// The backend stores integer cents and so does this app; nothing here does float
/// arithmetic on an amount. Formatting is a hand-written table rather than
/// `NumberFormatter` for the same reason the web client avoids `Intl`: its output moves
/// with the OS version, and EUR must stay byte-for-byte what the design system says
/// (U+202F grouping, comma decimal, U+00A0 before a trailing symbol, U+2212 minus).
enum Money {
    static let thinSpace = "\u{202F}"
    static let nbsp = "\u{00A0}"
    static let minus = "\u{2212}"

    struct Convention: Equatable {
        /// The symbol, or the ISO code when no symbol names this currency uniquely.
        let mark: String
        /// Whether the mark leads the digits (`£12.30`) or trails them (`12,30 €`).
        let lead: Bool
        let decimal: String
        let group: String
    }

    private static func continental(_ mark: String, lead: Bool) -> Convention {
        Convention(mark: mark, lead: lead, decimal: ",", group: thinSpace)
    }

    private static func anglo(_ mark: String, lead: Bool) -> Convention {
        Convention(mark: mark, lead: lead, decimal: ".", group: ",")
    }

    /// Conventions we are confident about. Everything else renders its ISO code.
    /// Keep in step with `CONVENTIONS` in `frontend/src/lib/money.ts`.
    private static let conventions: [String: Convention] = [
        "EUR": continental("€", lead: false),
        "GBP": anglo("£", lead: true),
        "USD": anglo("$", lead: true),
        "CHF": anglo("CHF", lead: true),
        "PLN": continental("zł", lead: false),
        "CZK": continental("Kč", lead: false),
        "HUF": continental("Ft", lead: false),
        "INR": anglo("₹", lead: true),
        "TRY": anglo("₺", lead: true),
        "ILS": anglo("₪", lead: true),
        "BRL": continental("R$", lead: true),
        "PHP": anglo("₱", lead: true),
        "THB": anglo("฿", lead: true),
    ]

    /// Reporting currencies the API accepts; mirrors `SUPPORTED_CURRENCIES` on the web.
    static let supportedCurrencies: [String] = [
        "EUR", "GBP", "USD", "CHF", "SEK", "NOK", "DKK", "PLN", "CZK", "HUF", "RON", "BGN",
        "TRY", "CAD", "AUD", "NZD", "SGD", "HKD", "CNY", "INR", "IDR", "MYR", "PHP", "THB",
        "ILS", "ZAR", "BRL", "MXN",
    ]

    static func convention(for currency: String) -> Convention {
        let code = currency.uppercased()
        return conventions[code] ?? continental(code, lead: false)
    }

    static func mark(for currency: String) -> String { convention(for: currency).mark }

    /// `currency` has no default on purpose: a default would be EUR, and every call
    /// site that forgot it would print euros over somebody's pounds.
    static func format(
        _ cents: Int64, currency: String, signed: Bool = false, symbol: Bool = true
    ) -> String {
        let c = convention(for: currency)
        let negative = cents < 0
        let abs = cents.magnitude
        let whole = group(String(abs / 100), with: c.group)
        let frac = twoDigits(abs % 100)
        let sign = negative ? minus : (signed ? "+" : "")
        let digits = "\(whole)\(c.decimal)\(frac)"
        if !symbol { return "\(sign)\(digits)" }
        if !c.lead { return "\(sign)\(digits)\(nbsp)\(c.mark)" }
        // Sign outside a leading mark (`−£0.95`), and a letter mark gets a no-break gap.
        let gap = c.mark.first?.isLetter == true && c.mark.first?.isASCII == true ? nbsp : ""
        return "\(sign)\(c.mark)\(gap)\(digits)"
    }

    /// Whole units (grouped) and the fraction, for the hero figure that sizes them apart.
    static func parts(_ cents: Int64, currency: String) -> (negative: Bool, whole: String, fraction: String) {
        let abs = cents.magnitude
        return (cents < 0, group(String(abs / 100), with: convention(for: currency).group), twoDigits(abs % 100))
    }

    /// Parse a typed amount ("12,50", "12.50", "1 200", "£3") into positive cents.
    /// Returns nil for anything that is not a positive amount. Never touches `Double`.
    ///
    /// Which of `.` and `,` is the decimal cannot be assumed. With both present the
    /// later one is the decimal. With only one, three trailing digits means grouping
    /// ("1,200" is twelve hundred), anything else a decimal ("12,50"). More than one
    /// occurrence is grouping by construction.
    static func parseCents(_ input: String, currency: String? = nil) -> Int64? {
        var cleaned = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let currency { cleaned = cleaned.replacingOccurrences(of: mark(for: currency), with: "") }
        cleaned = String(cleaned.filter { !$0.isWhitespace && $0 != "€" })
        if cleaned.isEmpty { return nil }

        let chars = Array(cleaned)
        let lastDot = chars.lastIndex(of: ".")
        let lastComma = chars.lastIndex(of: ",")
        var decimalAt: Int?
        if let d = lastDot, let c = lastComma {
            decimalAt = max(d, c)
        } else if let at = lastDot ?? lastComma {
            let sep = chars[at]
            let occurrences = chars.filter { $0 == sep }.count
            let trailing = chars.count - at - 1
            if occurrences == 1 && trailing != 3 { decimalAt = at }
        }

        let wholeChars = decimalAt.map { Array(chars[..<$0]) } ?? chars
        let fracChars = decimalAt.map { Array(chars[($0 + 1)...]) } ?? []
        let whole = wholeChars.filter { $0 != "." && $0 != "," }
        guard whole.allSatisfy(\.isASCIIDigit), fracChars.allSatisfy(\.isASCIIDigit) else { return nil }
        if whole.isEmpty && fracChars.isEmpty { return nil }

        // Cents from the first two fraction digits, rounded half-up on the third.
        let padded = fracChars + Array(repeating: Character("0"), count: max(0, 3 - fracChars.count))
        guard let units = Int64(whole.isEmpty ? "0" : String(whole)),
              let fracCents = Int64(String(padded[0..<2])),
              let third = Int64(String(padded[2]))
        else { return nil }
        let (scaled, o1) = units.multipliedReportingOverflow(by: 100)
        let (total, o2) = scaled.addingReportingOverflow(fracCents + (third >= 5 ? 1 : 0))
        guard !o1, !o2, total > 0 else { return nil }
        return total
    }

    /// An amount in a currency that is not yours: `45,00 USD`, digits in the reader's style.
    /// What VoiceOver should say for an amount. The on-screen string is built by hand
    /// (U+202F grouping, U+2212 minus) so it matches the web exactly, but those characters
    /// read badly aloud. This hands the system the exact decimal — `Decimal`, never a
    /// float — and lets it phrase the currency in the listener's own language.
    static func spoken(_ cents: Int64, currency: String, signed: Bool = false, locale: Locale = .current) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = currency
        f.locale = locale
        f.minimumFractionDigits = cents % 100 == 0 ? 0 : 2
        f.maximumFractionDigits = 2
        let value = Decimal(cents) / 100
        let text = f.string(from: value as NSDecimalNumber) ?? "\(cents) \(currency)"
        return signed && cents > 0 ? "plus \(text)" : text
    }

    static func formatForeign(_ cents: Int64, currency: String, base: String) -> String {
        "\(format(cents, currency: base, symbol: false))\(nbsp)\(currency.uppercased())"
    }

    private static func twoDigits(_ n: UInt64) -> String { n < 10 ? "0\(n)" : "\(n)" }

    private static func group(_ digits: String, with separator: String) -> String {
        var out = ""
        for (i, ch) in digits.enumerated() {
            if i > 0 && (digits.count - i) % 3 == 0 { out += separator }
            out.append(ch)
        }
        return out
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}

import XCTest
@testable import Frankly

/// A port of `frontend/src/lib/money.test.ts`. Expected strings are built from the same
/// code points the formatter uses, never typed: U+00A0 and U+202F look like spaces.
final class MoneyTests: XCTestCase {
    let thin = "\u{202F}"
    let nbsp = "\u{00A0}"
    let minus = "\u{2212}"

    private func eur(_ cents: Int64, signed: Bool = false, symbol: Bool = true) -> String {
        Money.format(cents, currency: "EUR", signed: signed, symbol: symbol)
    }

    func testEuroDecimals() {
        XCTAssertEqual(eur(1230), "12,30\(nbsp)€")
        XCTAssertEqual(eur(5), "0,05\(nbsp)€")
        XCTAssertEqual(eur(0), "0,00\(nbsp)€")
    }

    func testEuroGroupsWithThinSpace() {
        XCTAssertEqual(eur(124_730), "1\(thin)247,30\(nbsp)€")
        XCTAssertEqual(eur(123_456_789), "1\(thin)234\(thin)567,89\(nbsp)€")
    }

    func testTrueMinusAndPlusOnlyWhenAsked() {
        XCTAssertEqual(eur(-1230), "\(minus)12,30\(nbsp)€")
        XCTAssertEqual(eur(1230, signed: true), "+12,30\(nbsp)€")
        XCTAssertEqual(eur(0, signed: true), "+0,00\(nbsp)€")
    }

    func testLeadingMarks() {
        XCTAssertEqual(Money.format(124_730, currency: "GBP"), "£1,247.30")
        XCTAssertEqual(Money.format(124_730, currency: "USD"), "$1,247.30")
        XCTAssertEqual(Money.format(-1230, currency: "GBP"), "\(minus)£12.30")
        XCTAssertEqual(Money.format(1230, currency: "GBP", signed: true), "+£12.30")
        XCTAssertEqual(Money.format(124_730, currency: "CHF"), "CHF\(nbsp)1,247.30")
        for code in ["GBP", "USD", "INR", "CHF"] {
            XCTAssertTrue(Money.format(-95, currency: code).hasPrefix(minus), code)
        }
    }

    func testTrailingMarkAndIsoFallback() {
        XCTAssertEqual(Money.format(124_730, currency: "PLN"), "1\(thin)247,30\(nbsp)zł")
        XCTAssertEqual(Money.format(1230, currency: "SEK"), "12,30\(nbsp)SEK")
        XCTAssertEqual(Money.format(1230, currency: "ZZZ"), "12,30\(nbsp)ZZZ")
        XCTAssertEqual(Money.format(1230, currency: "gbp"), Money.format(1230, currency: "GBP"))
    }

    func testNeverAEuroSignForAnotherCurrency() {
        for code in Money.supportedCurrencies where code != "EUR" {
            XCTAssertFalse(Money.format(9999, currency: code).contains("€"), code)
        }
    }

    func testSymbolOption() {
        XCTAssertEqual(eur(40_000, symbol: false), "400,00")
        XCTAssertEqual(Money.format(40_000, currency: "GBP", symbol: false), "400.00")
        // Stripping " €" with an ordinary space is a no-op: the € follows U+00A0.
        XCTAssertEqual(eur(40_000).replacingOccurrences(of: " €", with: ""), eur(40_000))
    }

    func testParts() {
        let p = Money.parts(124_730, currency: "EUR")
        XCTAssertEqual(p.whole, "1\(thin)247")
        XCTAssertEqual(p.fraction, "30")
        XCTAssertFalse(p.negative)
    }

    func testParseAcceptsBothDecimalsAndGrouping() {
        XCTAssertEqual(Money.parseCents("12,50"), 1250)
        XCTAssertEqual(Money.parseCents("12.50"), 1250)
        XCTAssertEqual(Money.parseCents("1 200"), 120_000)
        XCTAssertEqual(Money.parseCents("1,200"), 120_000)
        XCTAssertEqual(Money.parseCents("1.234,56"), 123_456)
        XCTAssertEqual(Money.parseCents("1,234.56"), 123_456)
        XCTAssertEqual(Money.parseCents("8,40 €"), 840)
        XCTAssertEqual(Money.parseCents("5"), 500)
        XCTAssertEqual(Money.parseCents(",5"), 50)
    }

    func testParseRejectsNonAmounts() {
        XCTAssertNil(Money.parseCents(""))
        XCTAssertNil(Money.parseCents("0"))
        XCTAssertNil(Money.parseCents("-5"))
        XCTAssertNil(Money.parseCents("abc"))
        XCTAssertNil(Money.parseCents("99999999999999999999"))
    }

    func testParseStripsMarkAndRoundTrips() {
        XCTAssertEqual(Money.parseCents("£12.50", currency: "GBP"), 1250)
        XCTAssertEqual(Money.parseCents("$1,200", currency: "USD"), 120_000)
        for code in Money.supportedCurrencies {
            let rendered = Money.format(123_456, currency: code)
            XCTAssertEqual(Money.parseCents(rendered, currency: code), 123_456, code)
        }
    }
}

/// What VoiceOver hears. Exact (no float on the way) and free of the display-only
/// characters a screen reader stumbles over.
final class SpokenMoneyTests: XCTestCase {
    private let en = Locale(identifier: "en_US")

    func testSpokenIsExactAndPlain() {
        XCTAssertEqual(Money.spoken(1_250, currency: "EUR", locale: en), "€12.50")
        XCTAssertEqual(Money.spoken(-1_250, currency: "EUR", locale: en), "-€12.50")
        XCTAssertEqual(Money.spoken(120_000, currency: "GBP", locale: en), "£1,200")
        // Past 2^53 a Double would already have lost the last cent.
        XCTAssertEqual(Money.spoken(900_719_925_474_099_3, currency: "USD", locale: en), "$90,071,992,547,409.93")
    }

    func testSignedIncomeSaysPlus() {
        XCTAssertEqual(Money.spoken(500, currency: "EUR", signed: true, locale: en), "plus €5")
        XCTAssertEqual(Money.spoken(-500, currency: "EUR", signed: true, locale: en), "-€5")
    }

    func testNoDisplayOnlyCharacters() {
        for locale in [en, Locale(identifier: "de_DE"), Locale(identifier: "fr_FR")] {
            let text = Money.spoken(-123_456_789, currency: "EUR", locale: locale)
            XCTAssertFalse(text.contains("\u{2212}"), text)
        }
    }
}

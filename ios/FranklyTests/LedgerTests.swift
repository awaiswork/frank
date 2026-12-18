import XCTest
@testable import Frankly

/// The rules ported from the web client's `lib/`, checked against the same cases.
final class LedgerTests: XCTestCase {
    // MARK: Fixtures, decoded the way the app decodes the server

    private func decode<T: Decodable>(_ json: String) -> T {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return try! d.decode(T.self, from: Data(json.utf8))
    }

    private func category(_ id: String, _ name: String, kind: String = "expense") -> CategoryOut {
        decode("""
        {"id":"\(id)","name":"\(name)","kind":"\(kind)","color":null,
         "transaction_count":0,"budget_count":0,"recurring_count":0}
        """)
    }

    private func tx(_ kind: String, _ amount: Int64, base: Int64? = nil, category: String? = nil) -> TransactionOut {
        decode("""
        {"id":"\(UUID().uuidString)","kind":"\(kind)","amount_cents":\(amount),
         "base_amount_cents":\(base ?? amount),"currency":"EUR","fx_rate":null,
         "description":"x","merchant":null,"label":"x","occurred_on":"2026-06-14",
         "category_id":\(category.map { "\"\($0)\"" } ?? "null"),"account_id":null,
         "counter_account_id":null,"source":"manual","recurring_template_id":null,
         "created_at":"2026-06-14T09:00:00Z"}
        """)
    }

    private func label(_ label: String, _ categoryId: String, uses: Int) -> LabelSuggestion {
        decode(#"{"label":"\#(label)","category_id":"\#(categoryId)","uses":\#(uses)}"#)
    }

    // MARK: Category colour

    func testSeededNamesWinOverStoredColour() {
        XCTAssertEqual(CategoryTone.resolve(name: "Groceries", hex: "#E8995A"), .grocery)
        XCTAssertEqual(CategoryTone.resolve(name: "  eating out ", hex: nil), .dining)
    }

    func testPaletteHexMapsToItsTokenAndOtherHexIsKept() {
        XCTAssertEqual(CategoryTone.resolve(name: "Childcare", hex: "#62B0CE"), .transport)
        XCTAssertEqual(CategoryTone.resolve(name: "Childcare", hex: "#123456"), .custom("#123456"))
    }

    func testAnythingElseIsMuted() {
        XCTAssertEqual(CategoryTone.resolve(name: "Childcare", hex: nil), CategoryTone.none)
        XCTAssertEqual(CategoryTone.resolve(name: nil, hex: "red"), CategoryTone.none)
        XCTAssertEqual(CategoryTone.resolve(name: nil, hex: "#12345G"), CategoryTone.none)
    }

    // MARK: Ranking

    func testMostUsedFirstAndTiesKeepServerOrder() {
        let cats = [category("a", "A"), category("b", "B"), category("c", "C"), category("i", "Pay", kind: "income")]
        let used = [tx("expense", 100, category: "c"), tx("expense", 100, category: "c"), tx("expense", 100, category: "b")]
        XCTAssertEqual(Ledger.rankCategories(cats, transactions: used, kind: .expense).map(\.id), ["c", "b", "a"])
        // No uses at all: the server's order, untouched.
        XCTAssertEqual(Ledger.rankCategories(cats, transactions: [], kind: .expense).map(\.id), ["a", "b", "c"])
    }

    func testRankingOnlyCountsTheSameKind() {
        let cats = [category("a", "A"), category("b", "B")]
        let used = [tx("income", 100, category: "b"), tx("income", 100, category: "b")]
        XCTAssertEqual(Ledger.rankCategories(cats, transactions: used, kind: .expense).map(\.id), ["a", "b"])
    }

    // MARK: Category memory

    func testExactLabelIsRemembered() {
        let cats = [category("g", "Groceries")]
        XCTAssertEqual(Ledger.suggestCategory("Lidl", suggestions: [label("lidl", "g", uses: 1)], available: cats), "g")
    }

    func testPrefixOnlyWhenUniqueAndSeenTwice() {
        let cats = [category("g", "Groceries"), category("d", "Dining")]
        let seen = [label("starbucks", "d", uses: 3), label("stadium", "g", uses: 2)]
        // "sta" matches both: no answer rather than a guess.
        XCTAssertNil(Ledger.suggestCategory("sta", suggestions: seen, available: cats))
        XCTAssertEqual(Ledger.suggestCategory("starb", suggestions: seen, available: cats), "d")
        // Seen once is not a habit.
        XCTAssertNil(Ledger.suggestCategory("sta", suggestions: [label("starbucks", "d", uses: 1)], available: cats))
    }

    func testTooShortOrUnavailableSuggestsNothing() {
        let seen = [label("ab", "g", uses: 5), label("lidl", "gone", uses: 5)]
        XCTAssertNil(Ledger.suggestCategory("ab", suggestions: seen, available: [category("g", "G")]))
        XCTAssertNil(Ledger.suggestCategory("lidl", suggestions: seen, available: [category("g", "G")]))
    }

    // MARK: Day net

    func testDayNetIsSignedAndTransfersAreNeutral() {
        let day = [tx("expense", 1_000), tx("income", 5_000), tx("refund", 300), tx("transfer", 9_999),
                   tx("adjustment_up", 777), tx("adjustment_down", 555)]
        XCTAssertEqual(Ledger.dayNet(day), -1_000 + 5_000 + 300)
    }

    func testDayNetSumsTheReportingCurrencyAmount() {
        // 10 dollars that cost 9,20 €: the euro figure is what a euro total adds.
        XCTAssertEqual(Ledger.dayNet([tx("expense", 1_000, base: 920)]), -920)
    }

    // MARK: Onboarding suggestion

    func testSuggestedLimitsMatchTheWeb() {
        // 3 200 € income: rent 30% = 960, groceries 12% = 384 → 385, dining 8% = 256 → 255.
        XCTAssertEqual(Ledger.suggestLimit(name: "Bills", incomeCents: 320_000), 960)
        XCTAssertEqual(Ledger.suggestLimit(name: "Groceries", incomeCents: 320_000), 385)
        XCTAssertEqual(Ledger.suggestLimit(name: "Eating out", incomeCents: 320_000), 255)
        XCTAssertEqual(Ledger.suggestLimit(name: "Fun", incomeCents: 320_000), 190)
        // No income: 100. A tiny income: never below 10.
        XCTAssertEqual(Ledger.suggestLimit(name: "Fun", incomeCents: 0), 100)
        XCTAssertEqual(Ledger.suggestLimit(name: "Health", incomeCents: 10_000), 10)
    }

    // MARK: Inputs

    func testInputStringRoundTripsThroughTheParser() {
        for cents: Int64 in [0, 5, 50, 1_250, 120_000, 123_456] {
            let typed = Ledger.inputString(cents, currency: "EUR")
            XCTAssertEqual(Money.parseCents(typed, currency: "EUR") ?? 0, cents, typed)
        }
        XCTAssertEqual(Ledger.inputString(1_250, currency: "EUR"), "12,50")
        XCTAssertEqual(Ledger.inputString(1_250, currency: "GBP"), "12.50")
        XCTAssertEqual(Ledger.inputString(-805, currency: "EUR"), "-8,05")
    }

    func testSignedParseKeepsTheSign() {
        XCTAssertEqual(Ledger.parseSigned("-40", currency: "EUR"), -4_000)
        XCTAssertEqual(Ledger.parseSigned("\u{2212}12,50", currency: "EUR"), -1_250)
        XCTAssertEqual(Ledger.parseSigned("0", currency: "EUR"), 0)
        XCTAssertNil(Ledger.parseSigned("-", currency: "EUR"))
    }

    // MARK: Export

    func testCsvAmountsAreExactFromIntegers() {
        XCTAssertEqual(ExportCSV.decimal(1_234), "12.34")
        XCTAssertEqual(ExportCSV.decimal(5), "0.05")
        XCTAssertEqual(ExportCSV.decimal(-5), "-0.05")
        XCTAssertEqual(ExportCSV.decimal(100_000_000_001), "1000000000.01")
    }

    func testCsvQuotesAndUsesTheReportingAmount() {
        let csv = ExportCSV.build([tx("expense", 1_000, base: 920, category: "g")],
                                  categoryNames: ["g": "Say \"hi\""], currency: "EUR")
        let lines = csv.split(separator: "\n")
        XCTAssertEqual(lines[0], "Date,Description,Merchant,Category,Kind,Amount (EUR)")
        XCTAssertEqual(lines[1], #"2026-06-14,"x","","Say ""hi""",expense,9.20"#)
    }
}

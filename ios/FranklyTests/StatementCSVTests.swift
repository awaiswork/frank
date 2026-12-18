import XCTest
@testable import Frankly

/// The statement reader, against the same awkward cases as the web's `csv.test.ts`.
final class StatementCSVTests: XCTestCase {
    func testDelimiterIsCountedOutsideQuotes() {
        XCTAssertEqual(StatementCSV.sniffDelimiter("Date;Amount;Description\n1;2;3"), ";")
        XCTAssertEqual(StatementCSV.sniffDelimiter("\"Date,Description,Amount\"\nx"), ",")
        XCTAssertEqual(StatementCSV.sniffDelimiter("Date\tAmount\n"), "\t")
    }

    func testQuotesEscapesNewlinesBomAndBlankLines() {
        let text = "\u{FEFF}Date,Description,Amount\r\n2026-06-01,\"Shop, \"\"Big\"\"\nline two\",-12.50\r\n\r\n,,\n"
        let rows = StatementCSV.parse(text)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0], ["Date", "Description", "Amount"])
        XCTAssertEqual(rows[1], ["2026-06-01", "Shop, \"Big\"\nline two", "-12.50"])
    }

    func testEmptyFileIsNoRows() {
        XCTAssertEqual(StatementCSV.parse(""), [])
    }

    func testHeadersGuessEachRoleOnce() {
        // Each role is claimed once: "Value date" cannot be a second date, so it falls
        // through to the next role whose hint it contains ("value" → amount), as on the web.
        XCTAssertEqual(StatementCSV.guessColumns(["Date", "Value date", "Narrative", "Amount"]),
                       [.date, .amount, .description, .ignore])
        XCTAssertEqual(StatementCSV.guessColumns(["Date", "Details", "Paid out", "Paid in"]),
                       [.date, .description, .debit, .credit])
        XCTAssertEqual(StatementCSV.guessColumns(["Sort code", "Balance carried forward"]), [.ignore, .ignore])
        XCTAssertEqual(StatementCSV.guessColumns(["Buchungstag Datum", "Betrag", "Verwendungszweck"]),
                       [.date, .amount, .ignore])
    }

    func testAmountsKeepTheirSignAndBothConventions() {
        XCTAssertEqual(StatementCSV.parseAmount("-12.50"), -1_250)
        XCTAssertEqual(StatementCSV.parseAmount("12,50-"), -1_250)
        XCTAssertEqual(StatementCSV.parseAmount("(1,234.56)"), -123_456)
        XCTAssertEqual(StatementCSV.parseAmount("1.234,56 €"), 123_456)
        XCTAssertEqual(StatementCSV.parseAmount("£1,200"), 120_000)
        XCTAssertEqual(StatementCSV.parseAmount("+3"), 300)
        // Three digits after a lone separator are grouping; four are a decimal, rounded half up.
        XCTAssertEqual(StatementCSV.parseAmount("1.250"), 125_000)
        XCTAssertEqual(StatementCSV.parseAmount("0.1250"), 13)
        XCTAssertNil(StatementCSV.parseAmount(""))
        XCTAssertNil(StatementCSV.parseAmount("abc"))
    }

    func testDatesObeyTheFlagUnlessAPartSettlesIt() {
        XCTAssertEqual(StatementCSV.parseDate("03/04/2026", dayFirst: true), "2026-04-03")
        XCTAssertEqual(StatementCSV.parseDate("03/04/2026", dayFirst: false), "2026-03-04")
        XCTAssertEqual(StatementCSV.parseDate("25/04/2026", dayFirst: false), "2026-04-25")
        XCTAssertEqual(StatementCSV.parseDate("04/25/2026", dayFirst: true), "2026-04-25")
        XCTAssertEqual(StatementCSV.parseDate("2026-04-03", dayFirst: false), "2026-04-03")
        XCTAssertEqual(StatementCSV.parseDate("1.2.26"), "2026-02-01")
        XCTAssertNil(StatementCSV.parseDate("31/02/2026"))
        XCTAssertNil(StatementCSV.parseDate("yesterday"))
    }

    func testRowsReadThroughTheMappingAndRejectionsAreKept() {
        let rows = [
            ["01/06/2026", "Coffee", "-3,40"],
            ["02/06/2026", "Salary", "2500"],
            ["nope", "Bad date", "1"],
            ["03/06/2026", "No amount", ""],
            ["04/06/2026", "Zero", "0"],
        ]
        let built = StatementCSV.buildRows(rows, roles: [.date, .description, .amount])
        XCTAssertEqual(built.rows, [
            .init(occurredOn: "2026-06-01", amountCents: 340, description: "Coffee", kind: .expense),
            .init(occurredOn: "2026-06-02", amountCents: 250_000, description: "Salary", kind: .income),
        ])
        XCTAssertEqual(built.rejected.map(\.line), [3, 4, 5])
        XCTAssertEqual(built.rejected.map(\.reason), ["No date", "No amount", "Zero amount"])
    }

    func testPositiveIsSpendFlipsTheWholeFile() {
        let built = StatementCSV.buildRows([["2026-06-01", "Coffee", "3.40"]], roles: [.date, .description, .amount], positiveIsSpend: true)
        XCTAssertEqual(built.rows.first?.kind, .expense)
    }

    func testDebitCreditColumnsDecideDirectionWhateverTheSign() {
        let roles: [StatementCSV.Role] = [.date, .description, .debit, .credit]
        let built = StatementCSV.buildRows([
            ["2026-06-01", "Rent", "800.00", ""],
            ["2026-06-02", "Card", "-12.00", ""],
            ["2026-06-03", "Refund", "", "-20.00"],
        ], roles: roles)
        // A paid-out column is spending whether or not the bank writes a minus in it.
        XCTAssertEqual(built.rows.map(\.kind), [.expense, .expense, .income])
        XCTAssertEqual(built.rows.map(\.amountCents), [80_000, 1_200, 2_000])
    }

    func testMissingDescriptionAndLongOnesAreKept() {
        let long = String(repeating: "a", count: 600)
        let built = StatementCSV.buildRows([["2026-06-01", "", "1"], ["2026-06-01", long, "1"]], roles: [.date, .description, .amount])
        XCTAssertEqual(built.rows.map(\.description.count), [8, 500])
        XCTAssertEqual(built.rows.first?.description, "Imported")
    }
}

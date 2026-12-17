import XCTest
@testable import Frankly

/// End-to-end against a local API (`./dev.sh`), through the app's own `Session` and
/// `APIClient`: what the screens actually call, encoded and decoded the way they do it.
///
/// Off by default, so ⌘U never needs a server. To run:
///
///     TEST_RUNNER_FRANKLY_IT_EMAIL=you@example.com TEST_RUNNER_FRANKLY_IT_PASSWORD=… \
///       xcodebuild test -scheme Frankly -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
///       -only-testing:FranklyTests/LocalAPIIntegrationTests
///
/// The account must already exist and be verified. It is **deleted** at the end, which is
/// also the test of account deletion, so never point this at an account you want to keep.
@MainActor
final class LocalAPIIntegrationTests: XCTestCase {
    private let base = URL(string: "http://localhost:8000")!

    func testTheWholeMVPLoopAgainstALocalAPI() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let email = env["FRANKLY_IT_EMAIL"], let password = env["FRANKLY_IT_PASSWORD"] else {
            throw XCTSkip("Set FRANKLY_IT_EMAIL / FRANKLY_IT_PASSWORD to run against ./dev.sh")
        }

        let api = APIClient(baseURL: base)
        await api.clearLocalSession()
        let session = Session(api: api)

        // Sign in. The session also tells the server this device's timezone.
        guard case .signedIn = try await session.login(email: email, password: password) else {
            return XCTFail("expected to sign in")
        }
        let user = try XCTUnwrap(session.user)
        XCTAssertEqual(user.email, email)
        XCTAssertEqual(user.timezone, TimeZone.current.identifier)

        // Income: what lets safe-to-spend mean something.
        try await session.updateUser(UserUpdate(monthlyIncomeCents: 300_000))
        XCTAssertEqual(session.user?.monthlyIncomeCents, 300_000)

        // Log an expense the way the capture sheet does, from a typed amount.
        let categories: [CategoryOut] = try await api.get("categories")
        let groceries = try XCTUnwrap(categories.first { $0.kind == "expense" })
        let cents = try XCTUnwrap(Money.parseCents("12,50", currency: user.currency))
        let today = CalendarDate.string(from: Date(), timezone: session.user?.timezone)
        let created: TransactionOut = try await api.post(
            "transactions",
            body: TransactionCreate(
                kind: .expense, accountId: nil, amountCents: cents,
                description: "Integration test coffee", occurredOn: today, categoryId: groceries.id
            )
        )
        XCTAssertEqual(created.amountCents, 1250)
        XCTAssertEqual(created.baseAmountCents, 1250)
        XCTAssertEqual(created.occurredOn, today)

        // The list reports its own size; we read `total`, not the array.
        let page: TransactionsPage = try await api.get("transactions", query: ["page": "1"])
        XCTAssertGreaterThanOrEqual(page.total, 1)
        XCTAssertTrue(page.items.contains { $0.id == created.id })

        // A budget on that category sees the spend.
        let budget: BudgetActualOut = try await api.put(
            "budgets/\(groceries.id)", body: BudgetUpsertIn(limitCents: 20_000)
        )
        XCTAssertEqual(budget.limitCents, 20_000)
        XCTAssertEqual(budget.spentCents, 1250)

        // Home: both endpoints decode, and income is known now.
        let summary: InsightsSummaryOut = try await api.get("insights/summary")
        XCTAssertTrue(summary.safeToSpend.incomeKnown)
        XCTAssertEqual(summary.totals.spentCents, 1250)
        let _: DailyNoteOut = try await api.get("advisor/daily")

        // An expired access token is renewed from the refresh cookie, invisibly.
        await api.setAccessToken("expired-or-garbage")
        let me: UserOut = try await api.get("me")
        XCTAssertEqual(me.email, email)

        // A relaunch: a fresh client with no token restores from the stored cookie.
        let relaunched = APIClient(baseURL: base)
        let restored = await relaunched.refreshSession()
        XCTAssertTrue(restored, "the refresh cookie should survive into a new client")

        // Delete the entry, then the account. After that nothing can be renewed.
        try await api.delete("transactions/\(created.id)")
        try await session.deleteAccount(confirmingEmail: email)
        XCTAssertEqual(session.state, .signedOut)
        let afterDelete = await APIClient(baseURL: base).refreshSession()
        XCTAssertFalse(afterDelete)
    }
}

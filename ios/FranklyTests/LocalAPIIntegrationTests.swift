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

    func testEveryFeatureAgainstALocalAPI() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let email = env["FRANKLY_IT_EMAIL"], let password = env["FRANKLY_IT_PASSWORD"] else {
            throw XCTSkip("Set FRANKLY_IT_EMAIL / FRANKLY_IT_PASSWORD to run against ./dev.sh")
        }

        // The shared client is what every screen calls through `API`, and Debug points it
        // at localhost, so this exercises the real call sites rather than a copy of them.
        let api = APIClient.shared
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
        let groceries = try XCTUnwrap(categories.first { $0.kind == .expense })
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

        try await everyOtherScreen(today: today, timezone: user.timezone, groceries: groceries, coffee: created)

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

    /// Every screen past the MVP, each checked against the rule it exists to keep rather
    /// than against "the call returned". Runs on a fresh account holding one 12,50 coffee.
    private func everyOtherScreen(today: String, timezone: String?, groceries: CategoryOut, coffee: TransactionOut) async throws {
        let month = String(today.prefix(7))
        func spent() async throws -> Int64 { try await API.insights(month: month).totals.spentCents }
        func account(_ id: String) async throws -> AccountOut {
            let v1 = try await API.accounts(includeArchived: true).accounts.first { $0.id == id }
            return try XCTUnwrap(v1)
        }
        let v2 = try await spent()
        XCTAssertEqual(v2, 1250)

        // Accounts. A transfer between your own accounts moves no total and no spending.
        let everyday = try await API.createAccount(AccountCreate(name: "IT Everyday", type: .current, openingBalanceCents: 100_000, openedOn: today))
        let savings = try await API.createAccount(AccountCreate(name: "IT Savings", type: .savings, openingBalanceCents: 0, openedOn: today))
        let totalBefore = try await API.accounts().totalCents
        _ = try await API.createTransaction(TransactionCreate(
            kind: .transfer, accountId: everyday.id, counterAccountId: savings.id,
            amountCents: 20_000, description: "To savings", occurredOn: today
        ))
        let v3 = try await account(everyday.id).balanceCents
        XCTAssertEqual(v3, 80_000)
        let v4 = try await account(savings.id).balanceCents
        XCTAssertEqual(v4, 20_000)
        let v5 = try await API.accounts().totalCents
        XCTAssertEqual(v5, totalBefore, "a transfer cannot change the total")
        let v6 = try await spent()
        XCTAssertEqual(v6, 1250, "a transfer is not spending")

        // A refund gives spending back.
        _ = try await API.createTransaction(TransactionCreate(
            kind: .refund, amountCents: 250, description: "Coffee refund", occurredOn: today, categoryId: groceries.id
        ))
        let v7 = try await spent()
        XCTAssertEqual(v7, 1000)

        // Lending: money that is yours but not with you. Settling moves it back; neither is spending.
        try await API.lend(LendIn(person: "IT Sam", amountCents: 5_000, accountId: everyday.id, borrowing: false))
        let v8 = try await API.accounts().accounts.first { $0.type == .person && $0.name == "IT Sam" }
        let sam = try XCTUnwrap(v8)
        XCTAssertEqual(sam.balanceCents, 5_000)
        let v9 = try await account(everyday.id).balanceCents
        XCTAssertEqual(v9, 75_000)
        _ = try await API.createTransaction(TransactionCreate(
            kind: .transfer, accountId: sam.id, counterAccountId: everyday.id,
            amountCents: 5_000, description: "Sam paid back", occurredOn: today
        ))
        let v10 = try await account(sam.id).balanceCents
        XCTAssertEqual(v10, 0)
        let v11 = try await spent()
        XCTAssertEqual(v11, 1000, "lending is not spending")

        // Reconcile, both treatments. A correction agrees with the bank and is not spending;
        // money that really went and was never logged is.
        try await API.reconcile(everyday.id, ReconcileIn(actualBalanceCents: 79_000, treatment: .correction, categoryId: nil))
        let v12 = try await account(everyday.id).balanceCents
        XCTAssertEqual(v12, 79_000)
        let v13 = try await spent()
        XCTAssertEqual(v13, 1000, "a correction is not spending")
        try await API.reconcile(everyday.id, ReconcileIn(actualBalanceCents: 75_000, treatment: .real, categoryId: groceries.id))
        let v14 = try await account(everyday.id).balanceCents
        XCTAssertEqual(v14, 75_000)
        let v15 = try await spent()
        XCTAssertEqual(v15, 5_000, "money that really left is spending")

        // Goals.
        try await API.createGoal(GoalCreate(name: "IT Trip", targetCents: 10_000, dueDate: nil))
        let v16 = try await API.goals().first { $0.name == "IT Trip" }
        let goal = try XCTUnwrap(v16)
        try await API.contribute(goal: goal.id, cents: 2_500)
        let v17 = try await API.goals().first { $0.id == goal.id }?.contributedCents
        XCTAssertEqual(v17, 2_500)
        try await API.archiveGoal(goal.id)

        // Repeating: a future occurrence is a plan, forecast but never written, and skippable.
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timezone.flatMap(TimeZone.init(identifier:)) ?? .gmt
        let tomorrow = CalendarDate.string(from: cal.date(byAdding: .day, value: 1, to: .now)!, timezone: timezone)
        try await API.createRecurring(RecurringCreate(name: "IT Gym", kind: .expense, amountCents: 3_000, cadence: .monthly, startOn: tomorrow, categoryId: groceries.id))
        let v18 = try await API.recurring().first { $0.name == "IT Gym" }
        let gym = try XCTUnwrap(v18)
        XCTAssertEqual(gym.nextOn, tomorrow)
        let v19 = try await spent()
        XCTAssertEqual(v19, 5_000, "a plan is not a transaction")
        if tomorrow.hasPrefix(month) {
            let v20 = try await API.upcoming().first { $0.templateId == gym.id }?.skipped
            XCTAssertEqual(v20, false)
            try await API.skip(gym.id, on: tomorrow, skip: true)
            let v21 = try await API.upcoming().first { $0.templateId == gym.id }?.skipped
            XCTAssertEqual(v21, true)
            try await API.skip(gym.id, on: tomorrow, skip: false)
            let v22 = try await API.upcoming().first { $0.templateId == gym.id }?.skipped
            XCTAssertEqual(v22, false)
        }
        try await API.deleteRecurring(gym.id)
        let v23 = try await API.recurring().first { $0.id == gym.id }
        XCTAssertNil(v23)

        // Investments: a gain is on paper. It never reaches income, spending or the month.
        let incomeBefore = try await API.insights(month: month).totals.incomeCents
        try await API.createAsset(AssetCreate(name: "IT Fund", group: .investment, valueCents: 100_000, valuedOn: today))
        let v24 = try await API.assets().first { $0.name == "IT Fund" }
        let fund = try XCTUnwrap(v24)
        try await API.addContribution(asset: fund.id, AssetContributionIn(kind: .contribution, amountCents: 80_000))
        let v25 = try await API.portfolio().positions.first { $0.assetId == fund.id }?.gainCents
        XCTAssertEqual(v25, 20_000)
        try await API.value(asset: fund.id, cents: 110_000)
        let v26 = try await API.portfolio().positions.first { $0.assetId == fund.id }
        let position = try XCTUnwrap(v26)
        XCTAssertEqual(position.gainCents, 30_000)
        XCTAssertEqual(position.returnFraction ?? 0, 0.375, accuracy: 1e-9)
        let v27 = try await API.insights(month: month).totals.incomeCents
        XCTAssertEqual(v27, incomeBefore, "a paper gain is not income")
        let v28 = try await spent()
        XCTAssertEqual(v28, 5_000)
        let worth = try await API.netWorth()
        XCTAssertNotNil(worth.completeFrom)
        XCTAssertFalse(worth.points.isEmpty)
        try await API.archiveAsset(fund.id)

        // Categories: merging moves what was filed under one into the other.
        let temp = try await API.createCategory(CategoryCreate(name: "IT Snacks", kind: .expense, color: CategoryTone.palette[3]))
        let snack = try await API.createTransaction(TransactionCreate(
            amountCents: 300, description: "IT crisps", occurredOn: today, categoryId: temp.id
        ))
        _ = try await API.updateCategory(temp.id, CategoryUpdate(name: "IT Treats"))
        try await API.deleteCategory(temp.id, into: groceries.id)
        let v29 = try await API.categories().contains { $0.id == temp.id }
        XCTAssertFalse(v29)
        let merged = try await API.transactions(month: month, categoryId: groceries.id)
        XCTAssertTrue(merged.items.contains { $0.id == snack.id })
        let v30 = try await spent()
        XCTAssertEqual(v30, 5_300, "merging moves no money")

        // The weekly email: Monday is 0 everywhere.
        let n = try await API.updateNotifications(NotificationsUpdate(weeklyDigest: true, sendWeekday: 3, sendHour: 9))
        XCTAssertEqual([n.sendWeekday, n.sendHour], [3, 9])
        let v31 = try await API.notifications().sendWeekday
        XCTAssertEqual(v31, 3)

        // Statement import: a dry run writes nothing and flags the row that matches the
        // coffee; the real run skips it by default and imports the rest.
        let rows = [
            ImportRowIn(occurredOn: today, amountCents: coffee.amountCents, description: "COFFEE", kind: "expense"),
            ImportRowIn(occurredOn: today, amountCents: 700, description: "IT bakery", kind: "expense"),
        ]
        let dry = try await API.importRows(ImportIn(rows: rows, accountId: nil, allowDuplicates: []), dry: true)
        XCTAssertTrue(dry.dry)
        XCTAssertEqual(dry.duplicates.map(\.index), [0])
        let v32 = try await spent()
        XCTAssertEqual(v32, 5_300, "a dry run writes nothing")
        let real = try await API.importRows(ImportIn(rows: rows, accountId: nil, allowDuplicates: []), dry: false)
        XCTAssertEqual([real.imported, real.skipped], [1, 1])
        let v33 = try await spent()
        XCTAssertEqual(v33, 6_000)

        // Exports: every page of the month, and everything as JSON.
        let page = try await API.transactions(month: month)
        let v34 = try await API.allTransactions(month: month).count
        XCTAssertEqual(v34, page.total)
        let everything = try JSONSerialization.jsonObject(with: try await API.exportEverything()) as? [String: Any]
        XCTAssertNotNil(everything?["transactions"])

        // An account with entries can only be archived; a fresh one can be deleted.
        try await API.archiveAccount(everyday.id)
        let v35 = try await account(everyday.id).archivedAt
        XCTAssertNotNil(v35)
        let spare = try await API.createAccount(AccountCreate(name: "IT Spare", type: .cash, openingBalanceCents: 0, openedOn: today))
        try await API.deleteAccount(spare.id)
        let v36 = try await API.accounts(includeArchived: true).accounts.contains { $0.id == spare.id }
        XCTAssertFalse(v36)
    }
}

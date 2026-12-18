import Foundation

/// Every endpoint the app calls, typed, in one place (the counterpart of the web's
/// `api/hooks.ts`). Screens call these and never spell a path themselves. Nothing is
/// cached: each call is a fresh read, because a cached balance is a wrong number.
enum API {
    private static var c: APIClient { .shared }

    // MARK: Reference data

    static func features() async throws -> FeaturesOut { try await c.get("features") }
    static func categories() async throws -> [CategoryOut] { try await c.get("categories") }
    static func labels() async throws -> [LabelSuggestion] { try await c.get("transactions/labels") }

    static func accounts(includeArchived: Bool = false) async throws -> AccountsOut {
        try await c.get("accounts", query: includeArchived ? ["include_archived": "true"] : [:])
    }

    // MARK: Transactions

    static func transactions(month: String? = nil, q: String? = nil, categoryId: String? = nil, page: Int = 1) async throws -> TransactionsPage {
        var query: [String: String] = [:]
        if let month { query["month"] = month }
        if let q, !q.isEmpty { query["q"] = q }
        if let categoryId { query["category_id"] = categoryId }
        if page > 1 { query["page"] = String(page) }
        return try await c.get("transactions", query: query)
    }

    /// Every page of a month: what an export has to write, not the first fifty.
    static func allTransactions(month: String) async throws -> [TransactionOut] {
        var rows: [TransactionOut] = []
        var page = 1
        while true {
            let p = try await transactions(month: month, page: page)
            rows += p.items
            if !p.hasMore { return rows }
            page += 1
        }
    }

    static func createTransaction(_ body: TransactionCreate) async throws -> TransactionOut {
        try await c.post("transactions", body: body)
    }

    static func deleteTransaction(_ id: String) async throws { try await c.delete("transactions/\(id)") }

    static func importRows(_ body: ImportIn, dry: Bool) async throws -> ImportResult {
        try await c.post("transactions/import", query: dry ? ["dry": "true"] : [:], body: body)
    }

    // MARK: Insights and budgets

    static func daily() async throws -> DailyNoteOut { try await c.get("advisor/daily") }

    static func insights(month: String) async throws -> InsightsSummaryOut {
        try await c.get("insights/summary", query: ["month": month])
    }

    static func budgets(month: String) async throws -> [BudgetActualOut] {
        try await c.get("budgets", query: ["month": month])
    }

    static func setBudget(categoryId: String, month: String, limitCents: Int64) async throws {
        let _: BudgetActualOut = try await c.put("budgets/\(categoryId)", query: ["month": month], body: BudgetUpsertIn(limitCents: limitCents))
    }

    static func removeBudget(categoryId: String, month: String) async throws {
        try await c.delete("budgets/\(categoryId)", query: ["month": month])
    }

    // MARK: Categories

    static func createCategory(_ body: CategoryCreate) async throws -> CategoryOut { try await c.post("categories", body: body) }
    static func updateCategory(_ id: String, _ body: CategoryUpdate) async throws -> CategoryOut { try await c.patch("categories/\(id)", body: body) }

    /// Remove, or merge everything filed under it `into` another of the same kind.
    static func deleteCategory(_ id: String, into: String?) async throws {
        try await c.delete("categories/\(id)", query: into.map { ["into": $0] } ?? [:])
    }

    // MARK: Accounts and lending

    static func createAccount(_ body: AccountCreate) async throws -> AccountOut { try await c.post("accounts", body: body) }
    static func archiveAccount(_ id: String) async throws { let _: AccountOut = try await c.patch("accounts/\(id)", body: ArchiveIn()) }
    static func deleteAccount(_ id: String) async throws { try await c.delete("accounts/\(id)") }
    static func lend(_ body: LendIn) async throws { let _: AccountOut = try await c.post("accounts/lend", body: body) }

    static func reconcile(_ id: String, _ body: ReconcileIn) async throws {
        let _: AccountOut = try await c.post("accounts/\(id)/reconcile", body: body)
    }

    // MARK: Goals

    static func goals() async throws -> [GoalOut] { try await c.get("goals") }
    static func createGoal(_ body: GoalCreate) async throws { let _: GoalOut = try await c.post("goals", body: body) }
    static func archiveGoal(_ id: String) async throws { let _: GoalOut = try await c.patch("goals/\(id)", body: ArchiveIn()) }
    static func contribute(goal id: String, cents: Int64) async throws {
        let _: Empty = try await c.post("goals/\(id)/contributions", body: AmountIn(amountCents: cents))
    }

    // MARK: Recurring

    static func recurring() async throws -> [RecurringOut] { try await c.get("recurring") }
    static func detectedRecurring() async throws -> [DetectedRecurringOut] { try await c.get("recurring/detected") }
    static func upcoming() async throws -> [UpcomingOut] { try await c.get("recurring/upcoming") }
    static func createRecurring(_ body: RecurringCreate) async throws { let _: RecurringOut = try await c.post("recurring", body: body) }
    static func stopRecurring(_ id: String) async throws { let _: RecurringOut = try await c.patch("recurring/\(id)", body: ArchiveIn()) }
    static func deleteRecurring(_ id: String) async throws { try await c.delete("recurring/\(id)") }

    static func skip(_ templateId: String, on date: String, skip: Bool) async throws {
        if skip {
            let _: Empty = try await c.post("recurring/\(templateId)/skips", body: SkipIn(skipOn: date))
        } else {
            try await c.delete("recurring/\(templateId)/skips/\(date)")
        }
    }

    // MARK: Assets and net worth

    static func assets() async throws -> [AssetOut] { try await c.get("assets") }
    static func netWorth() async throws -> NetWorthOut { try await c.get("assets/net-worth") }
    static func portfolio() async throws -> PortfolioOut { try await c.get("assets/portfolio") }
    static func createAsset(_ body: AssetCreate) async throws { let _: AssetOut = try await c.post("assets", body: body) }
    static func value(asset id: String, cents: Int64) async throws { let _: AssetOut = try await c.post("assets/\(id)/valuations", body: ValuationIn(valueCents: cents)) }
    static func archiveAsset(_ id: String) async throws { let _: AssetOut = try await c.patch("assets/\(id)", body: ArchiveIn()) }
    static func addContribution(asset id: String, _ body: AssetContributionIn) async throws {
        let _: Empty = try await c.post("assets/\(id)/contributions", body: body)
    }

    // MARK: Me

    static func notifications() async throws -> NotificationsOut { try await c.get("notifications") }
    static func updateNotifications(_ body: NotificationsUpdate) async throws -> NotificationsOut {
        try await c.patch("notifications", body: body)
    }

    /// Everything on file, as the JSON the server builds (`/export`).
    static func exportEverything() async throws -> Data { try await c.raw("export") }

    // MARK: AI (only when `/features` says so)

    static func parse(_ text: String) async throws -> [NlDraft] { try await c.post("nl/parse", body: NlParseIn(text: text)) }
    static func adviceHistory() async throws -> [AdviceHistoryOut] { try await c.get("advisor/history") }
    static func setFollowed(_ id: String, _ followed: Bool) async throws {
        let _: AdviceHistoryOut = try await c.patch("advisor/\(id)", body: FollowedIn(userFollowed: followed))
    }
}

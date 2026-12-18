import Foundation

// Codable mirrors of `backend/app/schemas.py` (and `frontend/src/api/types.ts`, which
// mirrors the same thing). Unknown keys are ignored by the decoder. Every amount is
// `Int64` cents; fractions (`spent_fraction`, `return_fraction`) are presentation only
// and never used to compute an amount.
//
// Keys arrive snake_case and are converted by `APIClient`, so property names here are
// the camelCase form of the server's. Request bodies omit `nil` fields (synthesised
// `encodeIfPresent`); a body that must send an explicit `null` encodes it by hand.

// MARK: - Auth

struct TokenOut: Decodable, Sendable {
    let accessToken: String
}

struct MessageOut: Decodable, Sendable {
    let detail: String
    let retryAfterSeconds: Int?
}

struct TicketOut: Decodable, Sendable {
    let ticket: String
}

struct UserOut: Decodable, Sendable, Equatable {
    let id: String
    let email: String
    let currency: String
    let timezone: String?
    let monthlyIncomeCents: Int64?
    let emailVerified: Bool
    /// Whether `currency` can still change: false once anything is denominated in it.
    let currencyLocked: Bool
}

struct LoginIn: Encodable, Sendable {
    let email: String
    let password: String
    let rememberMe: Bool
}

struct RegisterIn: Encodable, Sendable {
    let email: String
    let password: String
}

struct EmailIn: Encodable, Sendable {
    let email: String
}

struct ResendCodeIn: Encodable, Sendable {
    let email: String
    let purpose: CodePurpose
}

enum CodePurpose: String, Encodable, Sendable, Hashable {
    case verify, reset
}

struct VerifyCodeIn: Encodable, Sendable {
    let email: String
    let code: String
}

struct ResetPasswordIn: Encodable, Sendable {
    let ticket: String
    let password: String
}

/// Only the fields being changed are sent: `nil` properties are omitted when encoded.
struct UserUpdate: Encodable, Sendable {
    var currency: String?
    var timezone: String?
    var monthlyIncomeCents: Int64?
}

struct FeaturesOut: Decodable, Sendable, Equatable {
    var aiEnabled = false
    var nlCapture = false
    var advisor = false
    var aiDailyNote = false

    static let allOff = FeaturesOut()
}

// MARK: - Daily note and insights

/// `unknown` = no income on file, so Frankly owes a setup prompt, not a verdict.
enum Mood: String, Decodable, Sendable {
    case go, wait, over, unknown
}

struct DailyNoteOut: Decodable, Sendable, Equatable {
    let date: String
    let mood: Mood
    let headline: String
    let note: String
    let streak: Int
}

struct SafeToSpendOut: Decodable, Sendable {
    /// False: no income on file, so `safeToSpendCents` is not a verdict and must not be shown.
    let incomeKnown: Bool
    let incomeCents: Int64
    let spentCents: Int64
    let remainingBudgetsCents: Int64
    let goalContributionsCents: Int64
    /// Recurring expenses still due this month: why the figure above moved.
    let upcomingCents: Int64
    let safeToSpendCents: Int64
}

/// What a month actually did. Deliberately not a forecast; see `SafeToSpendOut`.
struct MonthTotalsOut: Decodable, Sendable {
    let month: String
    let incomeCents: Int64
    let spentCents: Int64
    let netCents: Int64
    let entryCount: Int
}

struct CategorySpendOut: Decodable, Sendable {
    let categoryId: String?
    let categoryName: String?
    let color: String?
    let spentCents: Int64
}

struct BurnRateOut: Decodable, Sendable {
    let trailingDays: Int
    let totalSpentCents: Int64
    let dailyBurnCents: Int64
}

struct CategoryMoMOut: Decodable, Sendable {
    let categoryId: String?
    let categoryName: String?
    let color: String?
    let thisMonthCents: Int64
    let prevMonthCents: Int64
    let deltaCents: Int64
}

struct InsightsSummaryOut: Decodable, Sendable {
    let month: String
    let totals: MonthTotalsOut
    let safeToSpend: SafeToSpendOut
    let spendByCategory: [CategorySpendOut]
    let dailyBurn: BurnRateOut?
    let monthOverMonth: [CategoryMoMOut]
}

// MARK: - Categories

/// A category is only ever one of these two, and its own DB CHECK says so.
enum Kind: String, Codable, Sendable, CaseIterable, Identifiable {
    case expense, income
    var id: String { rawValue }
}

struct CategoryOut: Decodable, Sendable, Identifiable, Hashable {
    let id: String
    let name: String
    let kind: Kind
    let color: String?
    /// How much is filed under it, so deleting can say what it will do.
    let transactionCount: Int
    let budgetCount: Int
    let recurringCount: Int
}

struct CategoryCreate: Encodable, Sendable {
    let name: String
    let kind: Kind
    let color: String?
}

struct CategoryUpdate: Encodable, Sendable {
    var name: String?
    var color: String?
}

// MARK: - Accounts

/// `person` is someone you have lent to or borrowed from; the direction is the sign of
/// the balance, so one relationship has one number.
enum AccountType: String, Codable, Sendable, CaseIterable {
    case current, savings, cash, liability, person
}

struct AccountOut: Decodable, Sendable, Identifiable, Hashable {
    let id: String
    let name: String
    let type: AccountType
    let currency: String
    let openingBalanceCents: Int64
    let openedOn: String
    let archivedAt: String?
    /// Derived from the ledger on every read, never stored.
    let balanceCents: Int64
    let entryCount: Int

    /// Where money can be logged from or to: open, and not a person (lending has its
    /// own screen, where the direction and the wording make sense).
    var isSpendable: Bool { archivedAt == nil && type != .person }
}

struct AccountsOut: Decodable, Sendable {
    let accounts: [AccountOut]
    let totalCents: Int64
    /// nil until the first account exists. Balances only count entries from here on.
    let ledgerStartsOn: String?
}

struct AccountCreate: Encodable, Sendable {
    let name: String
    let type: AccountType
    let openingBalanceCents: Int64
    let openedOn: String
}

struct ArchiveIn: Encodable, Sendable {
    var archived = true
}

struct LendIn: Encodable, Sendable {
    let person: String
    let amountCents: Int64
    let accountId: String
    let borrowing: Bool
}

/// What a balance difference actually was. `correction` counts as nothing; `real` counts.
enum ReconcileTreatment: String, Encodable, Sendable {
    case correction, real
}

struct ReconcileIn: Encodable, Sendable {
    let actualBalanceCents: Int64
    let treatment: ReconcileTreatment
    let categoryId: String?
}

// MARK: - Transactions

/// Wider than `Kind`: money can move between your own accounts, come back from a
/// returned purchase, or be corrected against a real balance.
enum TxKind: String, Codable, Sendable, CaseIterable {
    case expense, income, transfer, refund
    case adjustmentUp = "adjustment_up"
    case adjustmentDown = "adjustment_down"

    /// What each kind does to a day's net (`NET_SIGNS` in `lib/net.ts`). An exhaustive
    /// switch, so a new kind cannot fall through to a default.
    var netSign: Int64 {
        switch self {
        case .income, .refund: 1
        case .expense: -1
        case .transfer, .adjustmentUp, .adjustmentDown: 0
        }
    }
}

struct TransactionOut: Decodable, Sendable, Identifiable, Hashable {
    let id: String
    let kind: TxKind
    /// nil: predates the ledger. Counts as spending, never toward a balance.
    let accountId: String?
    /// The far side of a transfer; nil for everything else.
    let counterAccountId: String?
    let recurringTemplateId: String?
    /// What it was, in the currency it happened in.
    let amountCents: Int64
    let currency: String
    /// The same money in your own currency, frozen when it was recorded.
    let baseAmountCents: Int64
    let description: String
    let merchant: String?
    /// `YYYY-MM-DD`, a calendar date in the user's timezone, not an instant.
    let occurredOn: String
    let categoryId: String?
    let source: String
    let createdAt: String

    var label: String { merchant ?? description }
}

/// One page, and enough to know it is one: use `total` and `hasMore`, never `items.count`.
struct TransactionsPage: Decodable, Sendable {
    let items: [TransactionOut]
    let total: Int
    let page: Int
    let pageSize: Int
    let hasMore: Bool
}

struct TransactionCreate: Encodable, Sendable {
    var kind: TxKind = .expense
    /// Omit for your own currency.
    var currency: String?
    /// With a foreign currency: what the statement says left the account. Wins over any rate.
    var baseAmountCents: Int64?
    var accountId: String?
    var counterAccountId: String?
    let amountCents: Int64
    let description: String
    var merchant: String?
    let occurredOn: String
    var categoryId: String?
}

/// A label the user has typed before, and where they filed it. Read back out of the
/// ledger rather than stored as a rule.
struct LabelSuggestion: Decodable, Sendable {
    /// Lower-cased and trimmed by the server.
    let label: String
    let categoryId: String
    let uses: Int
}

// MARK: - Import

struct ImportRowIn: Encodable, Sendable, Equatable {
    let occurredOn: String
    let amountCents: Int64
    let description: String
    let kind: String
    var categoryId: String?
}

struct ImportIn: Encodable, Sendable {
    let rows: [ImportRowIn]
    let accountId: String?
    let allowDuplicates: [Int]
}

/// A row that looks like something already on file. Advisory, never enforced.
struct ImportMatch: Decodable, Sendable, Hashable {
    let index: Int
    let existingId: String
    let existingDescription: String
    let occurredOn: String
    let amountCents: Int64
}

struct ImportResult: Decodable, Sendable {
    let imported: Int
    let skipped: Int
    let duplicates: [ImportMatch]
    let dry: Bool
}

// MARK: - Budgets

struct BudgetActualOut: Decodable, Sendable, Identifiable {
    let categoryId: String
    let categoryName: String
    let color: String?
    let limitCents: Int64
    let spentCents: Int64
    /// Presentation only (bar width). Never used to compute an amount.
    let spentFraction: Double
    let elapsedFraction: Double
    let onTrack: Bool
    var id: String { categoryId }
}

struct BudgetUpsertIn: Encodable, Sendable {
    let limitCents: Int64
}

// MARK: - Goals

struct GoalOut: Decodable, Sendable, Identifiable {
    let id: String
    let name: String
    let targetCents: Int64
    let dueDate: String?
    let archivedAt: String?
    let contributedCents: Int64
    let progressFraction: Double
}

struct GoalCreate: Encodable, Sendable {
    let name: String
    let targetCents: Int64
    let dueDate: String?
}

struct AmountIn: Encodable, Sendable {
    let amountCents: Int64
}

// MARK: - Recurring

enum Cadence: String, Codable, Sendable, CaseIterable {
    case weekly, monthly, yearly
}

struct RecurringOut: Decodable, Sendable, Identifiable {
    let id: String
    let name: String
    let kind: Kind
    let amountCents: Int64
    let cadence: Cadence
    let startOn: String
    let endOn: String?
    let categoryId: String?
    let accountId: String?
    let archivedAt: String?
    /// Derived from the schedule. nil once ended.
    let nextOn: String?
}

struct RecurringCreate: Encodable, Sendable {
    let name: String
    let kind: Kind
    let amountCents: Int64
    let cadence: Cadence
    let startOn: String
    var categoryId: String?
    var accountId: String?
}

/// A repeat the ledger shows that no template describes. Every field is evidence.
struct DetectedRecurringOut: Decodable, Sendable {
    let label: String
    let amountCents: Int64
    let cadence: Cadence
    let occurrences: Int
    let firstOn: String
    let lastOn: String
    let nextExpectedOn: String
    let categoryId: String?
    let accountId: String?
}

struct UpcomingOut: Decodable, Sendable {
    let templateId: String
    let name: String
    let kind: Kind
    let amountCents: Int64
    let occursOn: String
    let categoryId: String?
    let accountId: String?
    let skipped: Bool
}

struct SkipIn: Encodable, Sendable {
    let skipOn: String
}

// MARK: - Assets and net worth

enum AssetGroup: String, Codable, Sendable, CaseIterable {
    case physical, investment
}

struct AssetOut: Decodable, Sendable, Identifiable {
    let id: String
    let name: String
    let group: AssetGroup
    let archivedAt: String?
    /// The latest stated value. nil before anything has been said.
    let valueCents: Int64?
    let lastValuedOn: String?
    let daysSinceValued: Int?
}

struct AssetCreate: Encodable, Sendable {
    let name: String
    let group: AssetGroup
    let valueCents: Int64
    let valuedOn: String
}

struct ValuationIn: Encodable, Sendable {
    let valueCents: Int64
}

/// Money into an asset, or back out. Cost basis only: no balance moves.
enum AssetFlow: String, Codable, Sendable {
    case contribution, withdrawal
}

struct AssetContributionIn: Encodable, Sendable {
    let kind: AssetFlow
    let amountCents: Int64
}

struct PositionOut: Decodable, Sendable {
    let assetId: String
    let name: String
    let group: AssetGroup
    let basisCents: Int64
    let contributedCents: Int64
    let withdrawnCents: Int64
    let valueCents: Int64?
    let lastValuedOn: String?
    /// nil while never valued: unknown, not a total loss.
    let gainCents: Int64?
    /// nil when nothing was contributed: a percentage needs something to be one of.
    let returnFraction: Double?
}

struct PortfolioOut: Decodable, Sendable {
    let positions: [PositionOut]
    let basisCents: Int64
    let contributedCents: Int64
    let withdrawnCents: Int64
    let valueCents: Int64
    let gainCents: Int64
    let returnFraction: Double?
    /// Positions with no valuation, left out of the totals and counted here.
    let unvalued: Int
}

struct NetWorthPointOut: Decodable, Sendable {
    let on: String
    let accountsCents: Int64
    let assetsCents: Int64
    let totalCents: Int64
}

struct NetWorthOut: Decodable, Sendable {
    let points: [NetWorthPointOut]
    /// Earliest date the line is comparable. Before it, something now on file wasn't known.
    let completeFrom: String?
}

// MARK: - Notifications

struct NotificationsOut: Decodable, Sendable {
    let weeklyDigest: Bool
    /// 0 = Monday, matching Python's `date.weekday()` and the server's CHECK.
    let sendWeekday: Int
    /// 0–23, in the reader's own time zone.
    let sendHour: Int
}

struct NotificationsUpdate: Encodable, Sendable {
    var weeklyDigest: Bool?
    var sendWeekday: Int?
    var sendHour: Int?
}

// MARK: - AI (only ever reached when `/features` says so)

struct NlParseIn: Encodable, Sendable {
    let text: String
}

/// A draft from `POST /nl/parse`: not persisted; the user confirms it.
struct NlDraft: Decodable, Sendable {
    let kind: Kind
    let amountCents: Int64
    let description: String
    let merchant: String?
    let occurredOn: String
    let categoryId: String?
    let categoryName: String?
    let confidence: Double
}

enum VerdictKind: String, Codable, Sendable {
    case go, wait, skip
    case yourCall = "your_call"
}

struct Evidence: Codable, Sendable, Hashable {
    let label: String
    let value: String
}

struct AdviceVerdict: Decodable, Sendable {
    let id: String
    let verdict: VerdictKind
    let headline: String
    let evidence: [Evidence]
    let reasoning: String
    let disclaimer: String
}

struct AdviceHistoryOut: Decodable, Sendable, Identifiable {
    let id: String
    let question: String
    let amountCents: Int64?
    let verdict: VerdictKind?
    let reasoning: String
    let evidence: [Evidence]
    let userFollowed: Bool?
    let createdAt: String
}

struct AskIn: Encodable, Sendable {
    let question: String
}

struct FollowedIn: Encodable, Sendable {
    let userFollowed: Bool
}

/// For endpoints answering 204 No Content, and for requests with no body.
struct Empty: Codable, Sendable {}

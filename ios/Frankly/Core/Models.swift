import Foundation

// Codable mirrors of `backend/app/schemas.py`. Only what the MVP reads is declared;
// unknown keys are ignored by the decoder. Every amount is `Int64` cents.
//
// Keys arrive snake_case and are converted by `APIClient`'s decoder, so property
// names here are the camelCase form of the server's field names.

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

// MARK: - Home

enum Mood: String, Decodable, Sendable {
    case go, wait, over, unknown
}

struct DailyNoteOut: Decodable, Sendable {
    let date: String
    let mood: Mood
    let headline: String
    let note: String
    let streak: Int
}

struct SafeToSpendOut: Decodable, Sendable {
    let incomeCents: Int64
    let spentCents: Int64
    let remainingBudgetsCents: Int64
    let goalContributionsCents: Int64
    let upcomingCents: Int64
    let safeToSpendCents: Int64
    /// False: no income on file, so `safeToSpendCents` is not a verdict and must not be shown.
    let incomeKnown: Bool
}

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

struct InsightsSummaryOut: Decodable, Sendable {
    let month: String
    let totals: MonthTotalsOut
    let safeToSpend: SafeToSpendOut
    let spendByCategory: [CategorySpendOut]
}

// MARK: - Ledger

struct CategoryOut: Decodable, Sendable, Identifiable, Hashable {
    let id: String
    let name: String
    let kind: String
    let color: String?
}

struct AccountOut: Decodable, Sendable, Identifiable, Hashable {
    let id: String
    let name: String
    let type: String
    let currency: String
    let balanceCents: Int64
    let archivedAt: String?
}

struct AccountsOut: Decodable, Sendable {
    let accounts: [AccountOut]
    let totalCents: Int64
}

struct TransactionOut: Decodable, Sendable, Identifiable, Hashable {
    let id: String
    let kind: String
    let accountId: String?
    let counterAccountId: String?
    let currency: String
    let baseAmountCents: Int64
    let amountCents: Int64
    let description: String
    let merchant: String?
    /// `YYYY-MM-DD`, a calendar date in the user's timezone, not an instant.
    let occurredOn: String
    let categoryId: String?
    let source: String
    let createdAt: String
}

/// One page, and enough to know it is one: use `total` and `hasMore`, never `items.count`.
struct TransactionsPage: Decodable, Sendable {
    let items: [TransactionOut]
    let total: Int
    let page: Int
    let pageSize: Int
    let hasMore: Bool
}

/// The kinds this app lets someone write by hand. Transfers, refunds and adjustments
/// exist on the server and are shown in lists, but are not created from the MVP.
enum EntryKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case expense, income
    var id: String { rawValue }
    var label: String { self == .expense ? "Expense" : "Income" }
}

struct TransactionCreate: Encodable, Sendable {
    let kind: EntryKind
    let accountId: String?
    let amountCents: Int64
    let description: String
    let occurredOn: String
    let categoryId: String?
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

/// For endpoints answering 204 No Content, and for requests with no body.
struct Empty: Codable, Sendable {}

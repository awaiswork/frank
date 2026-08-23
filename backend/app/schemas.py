"""Pydantic v2 request/response models."""

from __future__ import annotations

import datetime as dt
import uuid
from typing import Literal
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from pydantic import BaseModel, ConfigDict, EmailStr, Field, field_validator

from app.core.currencies import is_supported

# Categories and parsed drafts are only ever one of these two — a category cannot be
# a transfer, and its own DB CHECK says so. Kept separate from TransactionKind so
# widening what a *transaction* can be does not quietly widen those.
Kind = Literal["expense", "income"]
TransactionKind = Literal[
    "expense",
    "income",
    "transfer",
    # A returned purchase: gives back spending rather than counting as income.
    "refund",
    # A reconciliation against the real balance. Two kinds so `amount_cents` stays a
    # positive magnitude and the direction keeps living in the kind.
    "adjustment_up",
    "adjustment_down",
]


class RegisterIn(BaseModel):
    email: EmailStr
    password: str = Field(min_length=8, max_length=128)


class LoginIn(BaseModel):
    email: EmailStr
    password: str = Field(min_length=1, max_length=128)
    # Picks the session lifetime, nothing else. The cookie's security attributes
    # are identical either way.
    remember_me: bool = False


class TokenOut(BaseModel):
    access_token: str
    token_type: str = "bearer"


class ForgotPasswordIn(BaseModel):
    email: EmailStr


class ResetPasswordIn(BaseModel):
    ticket: str = Field(min_length=1, max_length=512)
    password: str = Field(min_length=8, max_length=128)


class VerifyCodeIn(BaseModel):
    email: EmailStr
    # Exactly six digits. Validated here so a malformed code is rejected before
    # it costs the user one of their five attempts.
    code: str = Field(pattern=r"^\d{6}$")


class ResendCodeIn(BaseModel):
    email: EmailStr
    purpose: Literal["verify", "reset"] = "verify"


class TicketOut(BaseModel):
    """Proof that a reset code was checked, exchanged for a password change."""

    ticket: str


class HandoffIn(BaseModel):
    """The secret Google's callback handed the browser, exchanged for a session."""

    handoff: str = Field(min_length=1, max_length=512)


class MessageOut(BaseModel):
    """The deliberately incurious response.

    `/auth/forgot-password` answers with this whether or not the address belongs
    to anyone, so the shape and the values must not depend on what we found.
    `retry_after_seconds` is a constant from configuration for the same reason —
    a real per-user cooldown would leak existence by varying.
    """

    detail: str
    retry_after_seconds: int | None = None


class UserOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    email: EmailStr
    currency: str
    timezone: str | None
    monthly_income_cents: int | None
    email_verified: bool
    # Whether `currency` can still be changed. Derived rather than stored: it is simply
    # whether anything is yet denominated in it. Sent so the settings screen can say
    # "fixed, and here's why" instead of offering a picker that will 409 — and so the
    # rule has one definition, on the side that enforces it, rather than a client-side
    # approximation built from whatever rows a paginated list happened to return.
    currency_locked: bool


class UserUpdate(BaseModel):
    currency: str | None = Field(default=None, min_length=3, max_length=3)
    timezone: str | None = Field(default=None, max_length=64)
    monthly_income_cents: int | None = Field(default=None, ge=0)

    @field_validator("currency")
    @classmethod
    def _supported_currency(cls, v: str | None) -> str | None:
        """Reject a code we could not price anything against.

        Same reasoning as the timezone validator below, one layer up: the write edge is
        where a bad value is cheap to refuse, and `min_length=3` alone was letting
        `"XYZ"` through to become someone's reporting currency. Unlike the timezone,
        this one is validated on the way in *and* has a change guard in the router —
        because a reporting currency is not a display preference, it is the unit every
        stored `base_amount_cents` is denominated in.
        """
        if v is None:
            return None
        code = v.upper()
        if not is_supported(code):
            raise ValueError("Unsupported currency")
        return code

    @field_validator("timezone")
    @classmethod
    def _known_timezone(cls, v: str | None) -> str | None:
        """Reject anything the tz database doesn't know.

        The write edge is the only place this can be checked — Postgres cannot express
        "is a valid IANA name" as a CHECK. Reads deliberately do not validate, so a name
        that is retired from the tz database later degrades to UTC instead of failing
        every request the user makes.
        """
        if v is None:
            return None
        try:
            ZoneInfo(v)
        except (ZoneInfoNotFoundError, ValueError) as exc:
            raise ValueError("Unknown timezone") from exc
        return v


AccountType = Literal[
    "current",
    "savings",
    "cash",
    "liability",
    # Someone you have lent to or borrowed from. One type, not a receivable/payable
    # pair: the direction is the sign of the balance, so a person you have both lent
    # to and borrowed from stays one relationship with one number.
    "person",
]


class AccountCreate(BaseModel):
    name: str = Field(min_length=1, max_length=80)
    type: AccountType
    # Balance at the *start* of `opened_on`; entries on that day land on top of it.
    # Signed, unlike a transaction: a liability legitimately opens negative.
    opening_balance_cents: int = 0
    opened_on: dt.date | None = None  # None -> the user's today, in the router
    currency: str | None = Field(default=None, min_length=3, max_length=3)


class AccountUpdate(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=80)
    type: AccountType | None = None
    opening_balance_cents: int | None = None
    opened_on: dt.date | None = None
    archived: bool | None = None  # maps to archived_at, not a column


class AccountOut(BaseModel):
    id: uuid.UUID
    name: str
    type: str
    currency: str
    opening_balance_cents: int
    opened_on: dt.date
    archived_at: dt.datetime | None
    # Derived, never stored — see services/accounts.py.
    balance_cents: int
    entry_count: int


class LendIn(BaseModel):
    """Lend to, or borrow from, someone — in one step so no half-made person survives."""

    person: str = Field(min_length=1, max_length=80)
    amount_cents: int = Field(gt=0)
    # The account the money actually moves through.
    account_id: uuid.UUID
    # True when they are handing money to you, i.e. you are borrowing.
    borrowing: bool = False
    occurred_on: dt.date | None = None
    description: str | None = Field(default=None, max_length=500)


#: What a balance difference actually was. The two are not the same event and must not
#: land in the same place.
#:
#: `correction` — the ledger drifted. A rounding, a mistyped amount, a row entered twice.
#: No money moved, so it must not reach any spending figure: it writes
#: `adjustment_up`/`adjustment_down`, which every aggregate excludes by allow-list.
#:
#: `real` — money genuinely moved and was never logged. A card payment, a bank fee, some
#: interest. That *is* spending or income and has to count, or the month reads low for
#: ever and the app quietly understates what somebody spent.
#:
#: Treating every difference as a correction — which is what this did — is wrong in
#: exactly the direction that flatters the user, which is the worst direction to be wrong.
ReconcileTreatment = Literal["correction", "real"]


class ReconcileIn(BaseModel):
    """ "The real balance is X." What the difference *was* is the caller's to say."""

    actual_balance_cents: int
    occurred_on: dt.date | None = None  # None -> the user's today
    #: Defaults to `correction`, which is what this endpoint did before the choice
    #: existed — an existing caller keeps its behaviour rather than silently starting to
    #: write spending.
    treatment: ReconcileTreatment = "correction"
    #: Only meaningful for `real`, and only for a shortfall: money that turns out to have
    #: been spent can be filed where it belongs.
    category_id: uuid.UUID | None = None
    description: str | None = Field(default=None, max_length=500)


class AccountsOut(BaseModel):
    accounts: list[AccountOut]
    total_cents: int
    # None until the user has an account. The UI says "balances count from here" so a
    # total is never mistaken for one that covers the whole transaction history.
    ledger_starts_on: dt.date | None


Cadence = Literal["weekly", "monthly", "yearly"]


class RecurringCreate(BaseModel):
    name: str = Field(min_length=1, max_length=120)
    kind: Kind = "expense"
    amount_cents: int = Field(gt=0)
    cadence: Cadence = "monthly"
    start_on: dt.date | None = None  # None -> the user's today
    end_on: dt.date | None = None
    category_id: uuid.UUID | None = None
    account_id: uuid.UUID | None = None


class RecurringUpdate(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=120)
    amount_cents: int | None = Field(default=None, gt=0)
    cadence: Cadence | None = None
    end_on: dt.date | None = None
    category_id: uuid.UUID | None = None
    account_id: uuid.UUID | None = None
    archived: bool | None = None


class RecurringOut(BaseModel):
    id: uuid.UUID
    name: str
    kind: str
    amount_cents: int
    cadence: str
    start_on: dt.date
    end_on: dt.date | None
    category_id: uuid.UUID | None
    account_id: uuid.UUID | None
    archived_at: dt.datetime | None
    # Computed, not stored: the next date this falls due, or None once it has ended.
    next_on: dt.date | None


class UpcomingOut(BaseModel):
    """One occurrence still to come — computed, never stored."""

    template_id: uuid.UUID
    name: str
    kind: str
    amount_cents: int
    occurs_on: dt.date
    category_id: uuid.UUID | None
    account_id: uuid.UUID | None
    skipped: bool


class SkipIn(BaseModel):
    skip_on: dt.date


AssetGroup = Literal["physical", "investment"]


class AssetCreate(BaseModel):
    name: str = Field(min_length=1, max_length=80)
    group: AssetGroup = "physical"
    # Signed: a thing can be worth less than nothing.
    #
    # Optional, because an investment often begins as a cost with no value yet — money
    # sent to a broker that has not reported back. Omitting it creates no valuation, so
    # the asset contributes nothing to net worth and reports its gain as *unknown* rather
    # than as a total loss of everything put in.
    value_cents: int | None = None
    valued_on: dt.date | None = None  # None -> the user's today


class AssetUpdate(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=80)
    group: AssetGroup | None = None
    archived: bool | None = None


class ValuationIn(BaseModel):
    """What it is worth now.

    Deliberately carries no income/expense choice. A revaluation is a change in what
    something is *worth*, not money moving: a car losing €2,000 is not €2,000 of spending
    and a fund gaining €500 is not €500 of income. Letting either reach the spending
    figures would mean a house price rise increasing somebody's safe-to-spend, which is
    the most expensive kind of wrong this app could be.

    Money actually received or paid is a different event and is recorded as one — an
    `AssetContributionIn` below moves the cost basis, and the cash side is an ordinary
    transaction against the account it landed in.
    """

    value_cents: int
    valued_on: dt.date | None = None


AssetFlow = Literal["contribution", "withdrawal"]


class AssetContributionIn(BaseModel):
    """Money into an asset, or back out of it. Cost basis, and nothing else."""

    kind: AssetFlow = "contribution"
    amount_cents: int = Field(gt=0)
    occurred_on: dt.date | None = None  # None -> the user's today
    note: str | None = Field(default=None, max_length=200)


class AssetContributionOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    kind: AssetFlow
    amount_cents: int
    occurred_on: dt.date
    note: str | None


class PositionOut(BaseModel):
    """One asset and what it has done. See `services/investments` for the arithmetic."""

    asset_id: uuid.UUID
    name: str
    group: str
    basis_cents: int
    contributed_cents: int
    withdrawn_cents: int
    value_cents: int | None
    last_valued_on: dt.date | None
    #: None while the asset has never been valued — unknown, not zero.
    gain_cents: int | None
    #: None when nothing was contributed. A percentage needs something to be a
    #: percentage *of*, and 0% would be a claim where the truth is an absence.
    return_fraction: float | None


class PortfolioOut(BaseModel):
    positions: list[PositionOut]
    basis_cents: int
    contributed_cents: int
    withdrawn_cents: int
    value_cents: int
    gain_cents: int
    return_fraction: float | None
    #: Positions with no valuation, excluded from the totals above. Reported so a total
    #: can say what it covers instead of quietly leaving them out.
    unvalued: int


class AssetOut(BaseModel):
    id: uuid.UUID
    name: str
    group: str
    archived_at: dt.datetime | None
    # The latest stated value, and when it was stated. None before anything is said.
    value_cents: int | None
    last_valued_on: dt.date | None
    # Reported rather than judged: how stale a car and an index fund each are is not
    # the same question, and the answer belongs where it is being shown.
    days_since_valued: int | None


class NetWorthPointOut(BaseModel):
    on: dt.date
    accounts_cents: int
    assets_cents: int
    total_cents: int


class NetWorthOut(BaseModel):
    points: list[NetWorthPointOut]
    # Earliest date the line is comparable. Before it, something now on file was not
    # yet known, so a rise there is Frankly learning rather than the user gaining.
    complete_from: dt.date | None


class NotificationsOut(BaseModel):
    weekly_digest: bool
    #: Monday is 0, matching `date.weekday()` and the CHECK on the column.
    send_weekday: int
    send_hour: int


class NotificationsUpdate(BaseModel):
    weekly_digest: bool | None = None
    # Bounded here as well as in the database. The constraint is what makes a bad value
    # impossible; this is what makes it a 422 with a readable message instead of a 500
    # from a violated CHECK.
    send_weekday: int | None = Field(default=None, ge=0, le=6)
    send_hour: int | None = Field(default=None, ge=0, le=23)


class UnsubscribeIn(BaseModel):
    token: str = Field(min_length=1, max_length=512)


#: `#RRGGBB`, or nothing. Validated because the value is interpolated straight into a
#: `style` attribute on the client, and because a colour it cannot parse renders as the
#: fallback grey — which looks like a category that failed rather than one with no colour.
HEX_COLOR = r"^#[0-9A-Fa-f]{6}$"


class CategoryCreate(BaseModel):
    name: str = Field(min_length=1, max_length=40)
    kind: Kind = "expense"
    color: str | None = Field(default=None, pattern=HEX_COLOR)


class CategoryUpdate(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=40)
    color: str | None = Field(default=None, pattern=HEX_COLOR)
    #: Only while nothing is filed under it — see `routers/categories.update_category`.
    kind: Kind | None = None


class CategoryOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    name: str
    kind: Kind
    color: str | None
    #: How much is filed under it. Sent so that deleting one can say what it will do
    #: rather than doing it quietly — the rows do not vanish, they lose their category,
    #: and that is worth reading before confirming.
    transaction_count: int = 0
    budget_count: int = 0
    recurring_count: int = 0


class TransactionCreate(BaseModel):
    kind: TransactionKind = "expense"
    account_id: uuid.UUID | None = None
    # What it was in, if not your own money. The published rate for the day is used
    # unless `base_amount_cents` says what actually left the account — which a bank
    # statement does, and which is better evidence than any mid-market rate.
    currency: str | None = Field(default=None, min_length=3, max_length=3)
    base_amount_cents: int | None = Field(default=None, gt=0)
    # Required for a transfer and rejected otherwise — see `_require_transfer_shape`
    # in the router, and ck_transactions_transfer_shape behind it.
    counter_account_id: uuid.UUID | None = None
    amount_cents: int = Field(gt=0)
    description: str = Field(min_length=1, max_length=500)
    merchant: str | None = Field(default=None, max_length=200)
    occurred_on: dt.date
    category_id: uuid.UUID | None = None


class TransactionUpdate(BaseModel):
    kind: TransactionKind | None = None
    account_id: uuid.UUID | None = None
    counter_account_id: uuid.UUID | None = None
    amount_cents: int | None = Field(default=None, gt=0)
    description: str | None = Field(default=None, min_length=1, max_length=500)
    merchant: str | None = Field(default=None, max_length=200)
    occurred_on: dt.date | None = None
    category_id: uuid.UUID | None = None


class TransactionOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    kind: str
    account_id: uuid.UUID | None
    counter_account_id: uuid.UUID | None
    # What it was in, and what it came to. Equal, with a rate of 1, whenever the two
    # are the same currency.
    currency: str
    base_amount_cents: int
    # Set when a recurring template generated this row; null once the template is gone.
    recurring_template_id: uuid.UUID | None
    amount_cents: int
    description: str
    merchant: str | None
    occurred_on: dt.date
    category_id: uuid.UUID | None
    source: str
    created_at: dt.datetime


#: A single import request is capped. Not a business rule — a guard, so one dropped file
#: cannot turn into thousands of inserts on a free-tier instance. The client sends
#: batches; the user sees one number.
IMPORT_MAX_ROWS = 500


class ImportRow(BaseModel):
    """One line of a statement, already parsed into fields by the client.

    Parsing happens in the browser deliberately. A statement is the most sensitive file
    this app will ever touch, and keeping it client-side until the user has looked at what
    would be created means the server never receives the ones they chose not to import —
    and there is no upload endpoint, no temporary file, and nothing to clean up.

    Kinds are narrowed to what a statement line can be. A transfer is two accounts and
    cannot be read off one side of one statement, so it is not offered here: importing one
    as a transfer would need a counter account nobody stated.
    """

    occurred_on: dt.date
    amount_cents: int = Field(gt=0)
    description: str = Field(min_length=1, max_length=500)
    kind: Literal["expense", "income", "refund"] = "expense"
    category_id: uuid.UUID | None = None
    merchant: str | None = Field(default=None, max_length=200)


class ImportIn(BaseModel):
    rows: list[ImportRow] = Field(min_length=1, max_length=IMPORT_MAX_ROWS)
    #: Which account these lines belong to. One statement is one account, so it is stated
    #: once rather than per row — and it is what makes duplicate detection meaningful.
    account_id: uuid.UUID | None = None
    #: Rows the caller has been told look like duplicates and has chosen to import anyway.
    #: Indices into `rows`, so saying "keep this one" survives a re-check.
    allow_duplicates: list[int] = Field(default_factory=list)


class ImportMatch(BaseModel):
    """A row that looks like something already on file."""

    index: int
    existing_id: uuid.UUID
    existing_description: str
    occurred_on: dt.date
    amount_cents: int


class ImportResult(BaseModel):
    """What happened, or — with `dry` — what would.

    `duplicates` is advisory and never enforced. Two identical coffees on one day is a
    real thing that really happens, so a unique constraint here would refuse honest data;
    the app's job is to point at the pair and let the person say which it is.
    """

    imported: int
    #: Rows that matched something already on file and were left alone.
    skipped: int
    duplicates: list[ImportMatch]
    dry: bool


class DeleteAccountIn(BaseModel):
    """Confirmation for deleting an account: the address, typed out.

    Not the password. Google sign-ins have none, and locking them out of deleting their
    own account would be the app keeping data because the person could not phrase the
    request. The bearer token has already proved who this is — what the confirmation adds
    is deliberateness, and typing your own address is hard to do by accident.
    """

    email: EmailStr


class DetectedRecurringOut(BaseModel):
    """A repeat found in the ledger that no template describes.

    Every field is evidence rather than a conclusion, because this surface is making a
    claim and the person reading it should be able to check it: how many times, since
    when, how much, when the next one is due. "Netflix, monthly" on its own asks to be
    trusted; "9,99 € monthly, 7 times since January, next around the 14th" can be
    disagreed with.
    """

    label: str
    amount_cents: int
    cadence: Cadence
    occurrences: int
    first_on: dt.date
    last_on: dt.date
    next_expected_on: dt.date
    category_id: uuid.UUID | None
    account_id: uuid.UUID | None


class LabelSuggestion(BaseModel):
    """A label the user has typed before, and the category they filed it under.

    Not a rule anyone wrote — it is read back out of the ledger, so it is always what
    they actually did rather than what they once said they would do. Recategorise a
    transaction and the suggestion moves with it; there is no second copy to go stale.

    `uses` is sent so the client can be more cautious about a label seen once than about
    one seen twenty times, and so nothing has to guess at how confident to be.
    """

    #: Lower-cased and trimmed. Matching is the client's job, and it needs a stable key.
    label: str
    category_id: uuid.UUID
    uses: int


class TransactionsPage(BaseModel):
    """One page of transactions, and enough to know it *is* one page.

    A bare list could not say so, and nothing asked: the client requested page 1 and
    rendered whatever came back, so a month with more than `page_size` entries showed
    its most recent ones and looked complete. The export beside it wrote the same rows
    to a CSV and labelled them "N transactions in August" — a count that was true about
    the array and false about the month.

    `total` is therefore counted over the filters and *not* the page, because that is the
    number a caller is tempted to take from `len(items)`. Giving it to them is cheaper
    than hoping they notice they shouldn't.
    """

    items: list[TransactionOut]
    #: Matching the filters, ignoring pagination. What the month actually holds.
    total: int
    page: int
    page_size: int
    #: Derived here rather than left to the caller: `len(items) == page_size` is the
    #: obvious client-side guess and it is wrong on an exactly-full last page.
    has_more: bool


# --- Budgets -----------------------------------------------------------------


class BudgetUpsertIn(BaseModel):
    limit_cents: int = Field(gt=0)


class BudgetActualOut(BaseModel):
    """Budget vs. actual with pace (§6.2) — built from the aggregate dataclass."""

    model_config = ConfigDict(from_attributes=True)

    category_id: uuid.UUID
    category_name: str
    color: str | None
    limit_cents: int
    spent_cents: int
    spent_fraction: float
    elapsed_fraction: float
    on_track: bool


# --- Goals -------------------------------------------------------------------


class GoalCreate(BaseModel):
    name: str = Field(min_length=1, max_length=120)
    target_cents: int = Field(gt=0)
    due_date: dt.date | None = None


class GoalUpdate(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=120)
    target_cents: int | None = Field(default=None, gt=0)
    due_date: dt.date | None = None
    archived: bool | None = None


class GoalContributionIn(BaseModel):
    amount_cents: int = Field(gt=0)
    occurred_on: dt.date | None = None


class GoalContributionOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    amount_cents: int
    occurred_on: dt.date
    created_at: dt.datetime


class GoalOut(BaseModel):
    id: uuid.UUID
    name: str
    target_cents: int
    due_date: dt.date | None
    archived_at: dt.datetime | None
    contributed_cents: int
    progress_fraction: float


# --- Insights / Home aggregates ----------------------------------------------


class CategorySpendOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    category_id: uuid.UUID | None
    category_name: str | None
    color: str | None
    spent_cents: int


class SafeToSpendOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    income_cents: int
    spent_cents: int
    remaining_budgets_cents: int
    goal_contributions_cents: int
    # Recurring expenses still due this month — what a screen shows to explain why the
    # figure moved, rather than leaving it to drop unexplained.
    upcoming_cents: int
    safe_to_spend_cents: int
    # False -> we have no income to reason from; the client must not present
    # safe_to_spend_cents as a verdict (see aggregates.SafeToSpend).
    income_known: bool


class BurnRateOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    trailing_days: int
    total_spent_cents: int
    daily_burn_cents: int


class CategoryMoMOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    category_id: uuid.UUID | None
    category_name: str | None
    color: str | None
    this_month_cents: int
    prev_month_cents: int
    delta_cents: int


class MonthTotalsOut(BaseModel):
    """What came in, what went out, and the difference. Nothing modelled.

    Deliberately not `safe_to_spend`, which is a forecast: it subtracts budgets still
    unspent and money set aside for goals. Someone asking what a month actually did wants
    the two figures and their difference, with no projection in either.
    """

    model_config = ConfigDict(from_attributes=True)

    month: dt.date
    income_cents: int
    #: Signed like every spending figure here, so refunds subtract and a month of returns
    #: can legitimately be negative.
    spent_cents: int
    net_cents: int
    #: A net of zero from nothing and a net of zero from two hundred entries are
    #: different answers, so the count travels with the pair.
    entry_count: int


class InsightsSummaryOut(BaseModel):
    month: str  # YYYY-MM
    totals: MonthTotalsOut
    safe_to_spend: SafeToSpendOut
    spend_by_category: list[CategorySpendOut]
    daily_burn: BurnRateOut
    month_over_month: list[CategoryMoMOut]


# --- NL capture (M3) ---------------------------------------------------------


class NlParseIn(BaseModel):
    text: str = Field(min_length=1, max_length=500)  # §7a input limit


class ParsedTransactionOut(BaseModel):
    """A draft returned by /nl/parse — never persisted; the client confirms it."""

    kind: Kind
    amount_cents: int
    description: str
    merchant: str | None
    occurred_on: dt.date
    category_id: uuid.UUID | None
    category_name: str | None
    confidence: float


# --- Advisor (M4) ------------------------------------------------------------

Verdict = Literal["go", "wait", "skip", "your_call"]


class AdvisorAskIn(BaseModel):
    question: str = Field(min_length=1, max_length=300)  # §7a input limit
    amount_cents: int | None = Field(default=None, ge=0)


class EvidenceOut(BaseModel):
    label: str
    value: str


class AdviceHistoryOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: uuid.UUID
    question: str
    amount_cents: int | None
    verdict: Verdict | None
    reasoning: str
    evidence: list[EvidenceOut]
    user_followed: bool | None
    created_at: dt.datetime


class AdvisorFollowedIn(BaseModel):
    user_followed: bool


# --- Daily note (the hook) ---------------------------------------------------

Mood = Literal["go", "wait", "over", "unknown"]


class DailyNoteOut(BaseModel):
    date: dt.date
    mood: Mood
    headline: str
    note: str
    streak: int


# --- Feature flags -----------------------------------------------------------


class FeaturesOut(BaseModel):
    """What this deployment has switched on, so the client knows what to render.

    Presentation only — the server enforces the same flags on every billable
    route (app/features.py), so a client that ignores this gets a 503.
    """

    ai_enabled: bool
    nl_capture: bool
    advisor: bool
    ai_daily_note: bool

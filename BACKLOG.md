# BACKLOG — Frankly

The plan for taking Frankly from a spend tracker to the app that holds the whole
financial picture: accounts, transfers, recurring items, net worth, lending, and
eventually multi-currency.

**That roadmap is finished** (§4, phases 0–8, less the optional 7). §5 records what
shipped after it, from reviewing the built app rather than from the plan — mostly
corrections the plan never anticipated, because the roadmap was written against a
codebase that did not yet have the surfaces the bugs lived on.

This file is the durable record. `CLAUDE.md` holds invariants that are already true of
the code; this holds what is *going* to be true, why the order is what it is, and what
was deliberately rejected. Anything decided here and later contradicted needs a reason
written down, not a quiet reversal.

Two constraints govern everything below:

1. **Home is a ten-second glance, not a dashboard.**
2. **This holds real money. Correctness beats features.** `SafeToSpend.income_known` is
   the precedent — the app refuses to state a number it cannot justify. Every surface
   added here inherits that rule.

**Working agreement:** phases ship one at a time and each leaves the app fully working.
No phase depends on a later one. Within a phase: approach → approve → schema/migration
for review → approve → implement → diff → review → tests → stop.

---

## 1. Status

| Phase | Scope | Size | Status |
| --- | --- | --- | --- |
| 0a | Foundations — period helpers, schema-drift test, two bug fixes | S | **Done** |
| 0b | Per-user timezone | S | **Done** |
| 1 | Accounts (no transfers) | M | **Done** |
| 2a | Transfers | M | **Done** |
| 2b | Refunds + reconcile | M | **Done** |
| 3 | IOUs / informal lending | S | **Done** |
| 4a | Recurring — templates + materialisation | L | **Done** |
| 4b | Recurring — forecast + skip | M | **Done** |
| 5 | Assets + net worth trend | M | **Done** |
| 6 | Weekly digest email | L | **Done** |
| 7 | Income flows / allocation *(optional)* | S | Not started |
| 8a | Multi-currency groundwork (invisible) | M | **Done** |
| 8b | Foreign entry, rates, and the UI | L | **Done** |

The roadmap above is closed. Phase 7 was never built and is not scheduled — see §5.

### Beyond the roadmap — shipped 2026-08-23

Nine changes that came out of a review of the finished app rather than the original
plan. Several are bugs the roadmap never anticipated, and the ordering is deliberate:
nothing new was built until the app stopped stating figures it could not justify. The
ninth came from the user rather than the review. Detail in §5.

| # | Scope | Merged | Migration |
| --- | --- | --- | --- |
| 1 | Currency correctness, and locking the reporting currency | #23 | — |
| 2 | Pagination — the month list and export stop truncating silently | #24 | — |
| 3 | Custom categories: create, rename, recolour, delete, merge | #25 | — |
| 4 | Category memory — the ledger remembers where a label goes | #26 | — |
| 5 | Statement import, with advisory duplicate detection | #27 | **0019** |
| 6 | PWA — installable, opens before the server wakes | #28 | — |
| 7 | Detecting the subscriptions nobody declared | #29 | — |
| 8 | Full data export, and account deletion | #30 | — |
| 9 | Pointer cursors · reconcile intent · investments · month totals | #32 | **0020** |

---

## 2. Invariants this expansion adds

Each moves into `CLAUDE.md` as the work that establishes it lands. They are listed here
first so the reasoning survives even if a phase slips.

- **Direction filters on `transactions.kind` are always positive equality.** Never
  `!=`, never `NOT IN`. Today all six aggregates that touch transactions are written
  `kind == "expense"` or `kind == "income"`, which is precisely why a third kind is
  excluded from every one of them without a query edit. That property is load-bearing —
  preserve it deliberately in every new aggregate.
- **Account balances are always derived.** `opening_balance_cents` is the only stored
  money-position number in the schema. A stored balance rots the first time anything is
  edited, deleted or backdated, and it rots silently.
- **A balance counts only entries on or after the account's `opened_on`.** Transactions
  logged before the ledger existed carry `account_id = NULL` and contribute to spending
  analysis only. A balance derived from an incomplete log is confidently wrong, which is
  the failure `income_known` exists to prevent, one level down.
- **A transfer is one row**, with `counter_account_id` and no category, enforced by a
  CHECK constraint. Malformed transfers are unrepresentable, not merely untested.
- **Net worth history is derived, never snapshotted.** Manually-valued assets keep an
  append-only valuation log; everything else is reconstructed from the ledger.
- **A category must not carry both a budget and a recurring template.** Both model
  "money already spoken for", and running both double-subtracts from safe-to-spend.
- **`amount_cents` always denominates the transaction's own currency.** Base-currency
  conversion arrives as additional columns, never by rewriting `amount_cents`.
- **Home is a glance.** Any addition is paired with a removal. There is no global
  account filter — Home is all-accounts, unconditionally.

Added by the tranche of 2026-08-23:

- **The reporting currency is fixed once anything is denominated in it.** Every
  `base_amount_cents` is frozen in it at write time and every report sums that column,
  with nothing on the row recording which unit it holds. Changing it does not restate
  history — it puts two currencies in one column, undetectably. Settable while the ledger
  is empty, refused afterwards; `/me` reports `currency_locked` so the client states the
  rule rather than discovering it.
- **A list that is a page has to say so.** Any endpoint returning a capped slice returns
  the total over the same filters. `len(items)` is what a caller reaches for, and it is
  the wrong number; giving them the right one is cheaper than hoping they notice.
- **Duplicate detection is advisory, never a constraint.** Two identical coffees on one
  day is real. A unique key would make the second unrepresentable — refusing honest data
  to prevent a mistake. Report the match, skip by default, allow it anyway.
- **Never cache money on the client.** The service worker caches the shell and nothing
  from the API. A cached balance is a confidently wrong number, and offline it is as
  stale as the last signal while looking exactly like fact.
- **What the export ships is named column by column.** `SELECT *` would export the next
  secret column somebody adds. And every column not exported is named too, with a reason,
  so a new one fails the suite until somebody decides which it is.
- **Suggestions state their evidence, not their conclusion.** Anything the app infers —
  a category, a subscription — shows what it inferred it from and is never applied
  without a tap.
- **A balance difference is two events, and the app asks which.** Reconciling wrote a
  correction unconditionally, and corrections are outside every aggregate. That is right
  when the ledger drifted and wrong when the money really moved — and wrong in the
  direction that flatters the reader, which is the worst direction to be wrong. The
  direction comes from the *sign*, never from the caller, so a request claiming a
  shortfall was income is unrepresentable rather than validated.
- **A change in what something is worth is never income or spending.** A car depreciating
  is not €2,000 of spending and a fund rising is not €500 of income: no money moved. The
  revaluation flow therefore offers no income/expense choice at all, because a house price
  rise increasing somebody's safe-to-spend is the most expensive thing this app could get
  wrong. Selling is a different event, recorded as income against the account the money
  lands in.
- **Cost basis is isolated from cash, deliberately.** `asset_contributions` moves no
  balance and no aggregate reads it. That isolation is the whole reason it cannot
  double-count against the ordinary entry the user already records for the money leaving
  their account.
- **Any control that responds to a click says so.** Enforced once in `index.css` rather
  than per component — Tailwind v4's preflight sets `cursor: default` on buttons, so the
  default is wrong and a per-call-site fix has to be remembered for ever.

---

## 3. One-way-door register

Decided 2026-08-10. Changing any of these after data accumulates is a migration with
real edge cases, not a refactor.

| # | Decision | Ruling |
| --- | --- | --- |
| 1 | Transfer representation | **One row + `counter_account_id`**, not two linked rows. Two-row makes every future aggregate a place to forget the exclusion; one row makes half a transfer impossible. |
| 2 | What `amount_cents` denominates | **The transaction's own currency.** Storing base-converted amounts there destroys the native amount irrecoverably. |
| 3 | Account balance: stored or derived | **Derived, always.** |
| 4 | Net worth history | **Derived from an append-only valuation log**, not periodic snapshots. Snapshots and a ledger that disagree cannot be reconciled after the fact. |
| 5 | Ledger start date | **`opened_on` per account; pre-existing transactions stay `account_id = NULL`.** Never backfill history onto an account whose balance cannot be verified. |
| 6 | Period definition | **Calendar months stay.** But `Budget.month` is documented as *period start*, and all boundary math goes through one helper, so payday anchoring remains possible later as a helper change rather than a migration. |
| 7 | Splits | **Shape decided, build deferred.** If splits ever happen the answer is a `transaction_lines` child table. Parent/child transactions must not be built as a stopgap — the two models are incompatible. |
| 8 | Account currency | **`accounts.currency CHAR(3) NOT NULL` from Phase 1**, constrained to the user's base currency until Phase 8. This is the only multi-currency groundwork that must land early: currency is an account's identity, and adding it later means auditing every query that silently assumed homogeneity. |

Decided 2026-08-23, same standing:

| # | Decision | Ruling |
| --- | --- | --- |
| 9 | Can the reporting currency change? | **No, once anything is denominated in it.** Moving it for real is a conversion of every stored row — a migration with a rate policy, not a PATCH. |
| 10 | Which currencies are accepted at all | **Those the ECB publishes rates for, less the zero-decimal ones.** A reporting currency must be one we can price other money against; and a currency with no minor unit has no representation in a ledger that is integer cents end to end, so it is refused rather than mangled. |
| 11 | Where a statement is parsed | **In the browser.** The server never receives rows the user chose not to import, there is no upload endpoint, no temporary file, nothing in a request log. |
| 12 | Category memory: stored rules or derived? | **Derived from the ledger.** A rules table is a second copy of a fact the transactions already hold, and the two diverge the moment somebody recategorises a row. |
| 13 | Does a paper gain ever reach income? | **No.** Unrealised movement stays in the portfolio and out of every spending figure. Letting it in would make somebody's safe-to-spend depend on a house price, and unpicking that once figures had been read and acted on is not a migration. |
| 14 | Is cost basis linked to the account the money came from? | **No, for now.** A contribution records what an asset cost and nothing else. Linking it would need a transfer whose far side is not an account — unrepresentable — or an expense for money that was not spent, which corrupts every spending figure. Deferred with the precondition, see §6. |
| 15 | How is investment return measured? | **`(value − basis) ÷ contributed`.** Not time- or money-weighted, not annualised. Those measure a *manager*; this measures "am I ahead". They also have edge cases where they return a number that is defined and meaningless, and plain subtraction has none. |

Reversible, defer freely: recurring cadence model, digest content and cadence, IOU UI,
allocation buckets, FX provider choice, investment tracking depth, whether `/more`
becomes a route, the detector's thresholds, the CSV column-hint list.

---

## 4. Phases

### Phase 0a — Foundations · S · **done**

The safety net everything else lands on. **No migration** — see the correction below.

- All period arithmetic now comes from `aggregates.month_bounds` / `parse_month` /
  `days_in_period`. Removed `transactions._month_range` and the inline variants in
  `services/advisor.py` and `services/daily.py`. `Budget.month` is documented as
  *period start* (door 6), and `days_in_period` derives from `month_bounds` rather than
  the calendar, so re-anchoring periods stays a one-helper change.
- **`tests/test_schema_drift.py`** — runs the real migration chain against its own
  scratch database and autogenerates against `Base.metadata`, asserting an empty diff.
  Verified to fail on real drift, not merely to pass.
- Fixed archived goals leaking into `safe_to_spend`.
- Fixed the `savings_goals.archived_at` ORM/migration divergence.

**Correction to the original plan:** this was recorded as needing a migration. It did
not. Migration `0001` created `archived_at` as `timestamptz` correctly; the *model*
passed no type to `mapped_column` and inferred a naive `DateTime()` from its annotation.
The database was right and the ORM was wrong, so the fix is one type annotation. Which
is exactly the divergence the drift test exists to catch — tests build from the metadata,
production builds from the migrations, and nothing compared them.

*Risk:* low, and lower than planned with no migration involved. *Why first:* every later
phase adds migrations and period math.

Two behaviour changes, both covered by tests that were confirmed to fail beforehand:
safe-to-spend rises for anyone with an archived goal funded this month; and `days_left`
in `compute_mood` still excludes today (today's spend is already inside the burn rate) —
now pinned, because the natural rewrite of that arithmetic counts today twice and flips
moods from `go` to `wait`.

Deliberately **not** here: budget roll-forward. It is a real bug (see §6) but a product
decision, not a refactor. Also left alone: `seed_demo.py`'s three month helpers — a
standalone script with no runtime path and no coverage, so touching it is risk without
benefit.

---

### Phase 0b — Per-user timezone · S · **done**

`users.timezone` (IANA, nullable) plus `today_in(tz, *, now=None)` and the `Today`
FastAPI dependency in `app/deps.py`. **No router calls `dt.date.today()` any more** —
all eight sites take `Today`, which resolves the user's zone. A Settings picker writes
it, seeded from `Intl.supportedValuesOf('timeZone')` with the device zone detected.

Split out of Phase 0a because it is the only part needing a migration and it changes
what "today" means — a behaviour change that shouldn't ride along with a risk-free
refactor.

*Schema:* migration `0006`, one nullable column. Round-trips (`downgrade` → `upgrade`)
with the drift test still clean. No new dependency: verified `zoneinfo` resolves all 599
zones inside the real `python3.12-bookworm-slim` image, so no `tzdata` package is needed.

**Nullable rather than `NOT NULL DEFAULT 'UTC'`,** against the `currency` precedent: UTC
is a fallback, not an answer, so NULL has to keep meaning "never told us" — Phase 6 needs
that difference to know whether it can pick a send hour or must ask.

Two things worth remembering:

- **Production behaviour is unchanged; local dev behaviour is not.** The container runs
  UTC and NULL reads as UTC, so no deployed user sees a different date. But `date.today()`
  used to be *server-local*, so a developer machine off UTC now matches production
  instead of quietly disagreeing with it. A test asserting against `date.today()` caught
  exactly this.
- **`useUpdateMe` now invalidates via `invalidateMoney`,** not just `['insights']`. It had
  to: the daily note holds an hour-long `staleTime`, so a timezone (or income) change left
  it on screen contradicting the figure above it.

Accepted, not compensated for: changing zone can repeat a `daily_notes` date (the unique
constraint absorbs it) or skip one, breaking a streak. Rare and self-healing.

---

### Phase 1 — Accounts · M · **done**

Accounts exist, balances are real, a Wealth section shows them. No transfers yet.

**Three corrections to what was planned here:**

- **Reconcile moved to Phase 2.** It was recorded as widening `source`. That was wrong:
  `source` is provenance and no aggregate reads it. An adjustment moves a balance while
  being neither income nor expense, so it needs a **`kind`** — and it inherits exactly
  the double-counting problem transfers have. It belongs where the conservation test
  already guards that.
- **`physical` and `investment` are not account types.** An account has a *ledger*
  (entries move it); an asset has *valuations* (you state what it is worth). A car has no
  ledger. Types are `current | savings | cash | liability`, and Phase 5 owns valued
  things. Investments are genuinely dual-natured — contributions *and* market movement —
  which is a decision for the phase that is about it, not one to smuggle in here.
- **`sort_order` cut.** Ordered by type then name; a reorder UI can come later.

- `accounts`: `user_id, name, type, currency CHAR(3) NOT NULL, opening_balance_cents,
  opened_on DATE, archived_at, sort_order`.
  Types: `current | savings | cash | investment | physical | liability`.
- `transactions.account_id`, nullable, `ON DELETE RESTRICT` — never `SET NULL`, which
  would silently orphan entries and corrupt balances.
- Balance = `opening_balance_cents + Σ(entries where occurred_on >= opened_on)`.
- Account CRUD and archive. `QuickAdd` gains an account picker with a remembered default.
- New `/wealth` route: accounts grouped liquid / investments / physical, each with a
  balance and a total, plus a "Ledger starts <date>" line while it still matters.
**The balance is the first sign-based aggregation on the server**, and so the first place
a new kind can be silently mishandled: a `CASE … ELSE 0` contributes *nothing* for a kind
nobody remembered, so a transfer would move no money and the balance would just be wrong.
`services/accounts.BALANCE_SIGNS` is the single source of that CASE, and
`test_balance_signs_cover_every_kind` reads the permitted values straight out of the
`ck_transactions_kind` constraint. Widening that CHECK in Phase 2 fails the suite until
someone decides what the new kind does to a balance. Verified to fail, not merely to pass.

*Schema:* migration `0007` — `accounts` plus a nullable `transactions.account_id` with
`ON DELETE RESTRICT`, deliberately unlike `categories`' SET NULL: losing a category costs
a label, losing an entry costs money out of a balance with nothing on screen to explain
it. Purely additive, no backfill, round-trips down and up with the drift test clean.

Checked in a browser rather than only in tests: Wealth and the capture picker at 320px and
at desktop, negative balances rendering in `--over`, no console errors.

**Known rough edge:** in the capture sheet the account chips and the category chips are
two adjacent unlabelled pill rows, distinguished only by the category dots. Fine with
three accounts; worth revisiting with more.

---

### Phase 2a — Transfers · M · **done**

Split from refunds on risk profile, and the split earned itself: **transfers touch no
existing aggregate** — all six filter `kind` positively, so a third value is excluded
for free — while **refunds touch all six**. Keeping them apart is what let 2a assert
that every spending figure is byte-identical with transfers present, an assertion
simply unavailable if refunds rewrote those same queries in the same diff.

One row with `counter_account_id`, not a matched pair, guarded by
`ck_transactions_transfer_shape`: both ends present, different, and no category, so a
transfer can never reach a budget however the row is written.

**The balance query was rebuilt around legs, and that was the real work.** `LEG_SIGNS`
maps a kind to what it does to its own account *and* to a counter account, because a
transfer's effect depends on which account is being asked about. The flat `{kind: sign}`
map from Phase 1 could not express that, and its natural-looking fix — `"transfer": -1`
— takes money out of the source and puts it nowhere. That variant fails 7 tests,
including every conservation case; verified rather than assumed. Note the *guard* test
still passes there. It forces a decision; conservation checks the decision was right.

A transfer emits −x and +x, so conservation is a property of the query's shape rather
than something anyone has to remember.

*Schema:* migration `0008` — `counter_account_id` (`ON DELETE RESTRICT`), widened kind
CHECK, and the shape CHECK. Additive; existing rows satisfy it with no backfill.
Round-trips down and up with the drift test clean.

**A bug caught in design rather than in production:** `has_entries` looked only at
`account_id`, so an account that had only ever *received* transfers looked empty and
was offered for a deletion the RESTRICT foreign key would then refuse — a 500 where
the user deserved a sentence.

On the client, `lib/net.ts` replaces the `income ? +x : -x` reducer that would have
counted every transfer as spending. `Record<TransactionKind, number>` makes the
compiler refuse an unhandled kind, which is the type-level twin of the server guard —
and `net.test.ts` is its behavioural twin, since the type catches an *omitted* kind but
not a *wrong* sign.

Checked in a browser at 320px: "from Everyday to Savings" reads on one line, categories
disappear for a transfer, the destination list excludes the source, and a day of
nothing but moves nets `+0,00 €`.

**Deliberately not here:** goal contributions still write no transaction, so
`safe_to_spend` can still double-subtract if the bank move is also logged. Transfers do
not make it worse — they are excluded from safe-to-spend — and linking goals to accounts
is its own change, not one to bundle with a balance-query rewrite.

---

### Phase 2b — Refunds + reconcile · M · **done**

The first change to rewrite the spending aggregates. Five of the six now sign their
sums through one helper (`SPEND_SIGNS` + `_spent()` + `_is_spend()`) rather than five
copies of the rule.

**A refund is a negative expense, not income.** It gives back the category's spend, the
budget's allowance and the burn rate, and leaves what someone earned alone — logged as
income it would inflate earnings *and* raise safe-to-spend, counting the money twice.
Stored as a positive magnitude with direction in the kind, the pattern the schema
already uses. Rejected: negative-amount expenses, which need no aggregate changes at
all but relax `amount_cents > 0` for every row.

**The invariant needed restating, and that is the durable result of this phase.**
"Positive equality" was too narrow once filters became `IN ('expense','refund')`. The
real property is: **allow-list, never deny-list.** `!= 'income'` selects the same rows
today and diverges the moment a kind is added. `test_spend_signs_are_an_allow_list`
asserts the partition — which kinds are spending, which are deliberately outside every
figure — so a new kind has to declare its side. Verified: swapping the allow-list for
`!= 'income'` fails three tests.

**Reconcile writes a visible correction**, as `adjustment_up` / `adjustment_down`. Two
kinds rather than one signed amount keeps `amount_cents > 0` intact. Rejected: quietly
editing `opening_balance_cents`, which needs no migration but makes "the balance at the
start of `opened_on`" false, silently moves every past balance, and leaves nothing on
screen to say a correction happened. The form states the correction it will write
before writing it, and the row appears in Activity.

*Schema:* migration `0009` — widened kind CHECK, plus `source` gaining `reconcile`
(provenance only; no aggregate reads it). Additive, round-trips.

**Caught by measuring rather than assuming:** the refund row action was `opacity-0` but
still reserved 38px, and on a 320px row that came straight out of the merchant name —
"jacket" rendered as "j…". Now `hidden` below `sm`, where there is no room for it
anyway. The four-segment capture row, which I expected to overflow at 320px, fits.

Checked end to end in a browser: a €40 jacket refunded leaves spend at 0, income
unchanged at 320000, the balance restored, and the day's net at `+0,00 €`.

**Known gap:** row actions (Refund, and the pre-existing Delete) are hover-only, so
they are desktop-only. A standalone refund is reachable on a phone through the capture
sheet's Refund mode; deleting on a phone was already unreachable and remains so.

---

### Phase 3 — IOUs / informal lending · S · **done**

"I lent Sam €50", with partial repayments and settling. The smallest phase so far,
because an IOU is a transfer between one of your accounts and a person's — conservation,
the shape constraint and the exclusion from every spending figure all arrived already
built from 2a.

**Two corrections to what was planned, both shrinking it:**

- **One account type, not a `receivable`/`payable` pair.** The direction is the sign of
  the balance. A pair cannot represent having lent Sam 50 *and* borrowed 80 from Sam —
  that is one relationship worth −30, and a pair leaves two accounts for one person that
  a reader has to net in their head. Grouping by sign is also truer than grouping by a
  label chosen at creation: a balance cannot go stale.
- **No `counterparty_name` column.** The account's `name` is the person. A second field
  would have to agree with the one beside it forever.

So the schema change is one CHECK value — migration `0010`, nothing else.

**The latent bug this would have hit.** `Wealth.tsx` mapped over a list of groups and
filtered by type, so an account whose type was in no group rendered **nowhere** while
still counting toward the total — the rows would have stopped adding up to the figure
above them with nothing on screen to say why. TypeScript did not catch it: the list
shape compiled fine. It is now an exhaustive `switch` with a `never` fallthrough, so a
new account type fails the build until it is placed. Verified by adding a fake type.

**Caught by a test rather than in review:** the endpoint created the person *before*
validating the source account, so a failure left a half-made person behind. Nothing
committed, so the session discarded it — but "no orphan survives" resting on transaction
semantics is thin. It now validates everything before writing anything.

Checked end to end: lend Sam 50, borrow 80 back, lend Alex 25, settle Alex. Sam nets to
one balance of −30, the total never moves off 1000,00 €, no spending figure changes, and
the visible Wealth rows sum to exactly the displayed total.

Person accounts are filtered out of the capture sheet — you do not buy coffee "from Sam".

---

### Phase 4a — Recurring: templates + materialisation · L · **done**

Rent stops needing typing. A template describes the schedule; occurrences whose date
has arrived become **ordinary transactions**, so spending, budgets, balances and the
daily note see them without knowing they were generated. Nothing in the future is
stored, and nothing counts as spent before it has been.

**Sized L, not M** — the backlog was optimistic. Two schema objects, date arithmetic, a
write-on-read service with concurrency handling, a dependency plus its coverage test, a
CRUD router and a screen, even after the cuts below.

**Two things cut, one for a reason worth keeping:**

- **Variable amounts.** Materialising an estimate creates a row that *looks* like a
  transaction and isn't — it would land in `spend_by_category`, the burn rate and
  safe-to-spend at a number the app **guessed**. That is the app asserting a figure it
  does not know, which is what `income_known` exists to prevent one level down. A
  design problem, not a bolt-on.
- **Skip.** Skipping a future occurrence barely shows until forecasting exists, and
  "this one didn't happen" is already covered by deleting the row. It belongs with 4b.

**`last_materialised_on` is the design.** Asking the transactions table "is there a row
for this date?" would resurrect an entry the user deleted, on their next page load, for
ever. Generation only ever moves forward from that column, so a deleted row stays
deleted — verified by sabotage, and by deleting a July rent and hammering every money
route. It is also what keeps this cheap: the ordinary case is one indexed read
returning nothing.

The **partial unique index** is the separate concern — two requests reading the same
stale value would both insert; the database refuses the second.

**Writes on GET, and a test so a route cannot be forgotten.** Materialised rows must
exist before any money figure is computed, which is four routers plus the recurring
list itself (its `next_on` is derived from how far generation has reached). A helper
called in five places is four places to forget, so it is a dependency and
`test_every_money_route_is_up_to_date` asserts every one of them declares it. Verified
by removing it from `/insights/summary`.

**Semantics that cost nothing.** Generated rows are ordinary transactions and generation
only runs to today, so "edit this one" is editing a transaction and "edit this and all
future" is editing the template — rows already written keep what was actually paid.
`ON DELETE SET NULL` on the link, unlike `account_id`'s RESTRICT: deleting a template
must not delete rent that really left.

**Month-end clamping tracks the anchor**: the 31st becomes the 28th in February and
returns to the 31st in March, rather than drifting down and staying there.

*Schema:* migration `0011` — `recurring_templates`, `transactions.recurring_template_id`,
the partial unique index, `source` gaining `recurring`. Additive, round-trips.

**Worth knowing:** a backdated template generates its history, and those rows are dated
before a new account's `opened_on`, so they count as spending but not against the
balance. That is the Phase 1 ledger rule working correctly — the opening balance already
reflects them — but it reads as surprising the first time.

---

### Phase 4b — Recurring: forecast + skip · M · **done**

Upcoming recurring expenses are held back from safe-to-spend, and one occurrence can be
skipped before it happens.

**The rule this backlog proposed was wrong, and got replaced rather than added.** It
said a category must not carry both a budget and a recurring template, warned about at
creation. But a Bills budget of 900 covering a fixed 800 rent *and* a variable water
bill is entirely reasonable, and that rule forbids it — while only ever being a warning,
so the double count stayed reachable anyway.

The correct answer is arithmetic, not policy: **`max(budget_remaining, upcoming)` per
category**, never the sum.

| Situation | Budget left | Still to come | Reserved | Why |
| --- | --- | --- | --- | --- |
| Bills budget covers the rent | 900 | 800 | **900** | the budget already accounts for it |
| Rent, no budget | — | 800 | **800** | the rent happens anyway |
| Budget set too low | 100 | 800 | **800** | the rent ignores the limit written down |

No user-facing rule, no warning, nothing to maintain. Verified by sabotage — summing
instead of maxing fails with `assert 170000 == 90000`, exactly the month's rent — and
live: adding an 800 rent inside a 900 Bills budget left safe-to-spend unmoved at
2100,00 €.

**Income is never forecast.** A recurring salary and `monthly_income_cents` are the same
statement twice; counting an upcoming salary would inflate the month by a month's pay
for anyone who has stated both. (A recurring salary arguably ought to satisfy
`income_known` for someone who never stated a figure — genuinely useful, touches the
most safety-critical flag in the app, and therefore its own change.)

**The figure has to explain itself.** `safe_to_spend` reports `upcoming_cents` and Home's
existing subline gained one clause: *"800,00 € of repeating bills is already held back."*
A hero number dropping by a month's rent with nothing to say why is the unexplained
movement this app exists not to show. Upcoming occurrences are listed on the Repeating
screen, not on Home — Home is already four viewport-heights and needs the removal
conversation first.

**Skip** (`recurring_skips`, migration `0012`) suppresses a date in both places: never
materialised, never forecast. Only one of the two would be a bug in opposite directions.
Skipping a past date is refused — by then the row either exists (delete it) or generation
has moved past it, and a skip would change nothing while looking as though it had.

*Structural note:* `safe_to_spend` is no longer one statement. The budget remainder comes
back per category and the two-way `max` folds in Python, because occurrence dates are
computed there. The aggregation is still set-based SQL; it is just less of a showpiece.

**A latent bug from 4a, found by chasing a circular import:** `_add_months` clamped month
ends using `aggregates.days_in_period`, which answers *"how long is the budgeting
period"*. That equals a calendar month today and would not if periods were ever anchored
to a payday — a monthly recurrence would then clamp to the wrong length. It uses
`calendar` directly now, with the distinction written down.

**Also fixed:** `next_on` named a date the user had just skipped.

---

### Phase 5 — Assets + net worth trend · M · **done**

`assets` + append-only `asset_valuations`, and net worth as a derived time series. The
counter-proposal from the original planning session, built.

**The argument against snapshots, demonstrated rather than asserted.** Live: a car
valued only today made net worth "jump" 2 500 → 10 500 on one point, with `complete_from`
correctly marking the whole earlier line as incomplete. Stating what the car had been
worth in February then rewrote the trend from February and moved `complete_from` back
with it. A snapshot taken in February could not have been corrected by information that
arrived in August — it would have sat there disagreeing with the ledger, with no way to
tell which was right.

**The honesty problem is the real work here.** Value something for the first time and net
worth rises by it — nothing was gained; Frankly was told something. Rejected: extending
the earliest valuation backwards (fabrication) and hiding the trend until everything is
valued (useless). Instead `complete_from` is the earliest date at which every account and
live asset was already known; the line is drawn dashed before it, and says why.

**I then made that exact mistake in my own component and caught it on screen.** The
caption read *"Up 10 500,00 € over this stretch"* — measured from a point the caption
itself says is not comparable, asserting precisely what the dashing warns against. It now
measures from `complete_from` ("Down 1 500,00 € since February 2026"), with a test
confirmed to fail otherwise.

**Selling needs no special case:** an archived asset counts its last stated value up to
`archived_at` and nothing after, so the trend falls on the day of the sale by itself.

*Schema:* migration `0013` — `assets`, `asset_valuations` with one valuation per asset
per day. `value_cents` is signed, unlike every other money column, because a thing can be
worth less than nothing.

*Query shape:* two queries and a Python fold, not one windowed statement. The constraint
that matters here is round trips behind a cold start, and an as-of join plus a running
total in a single statement is materially harder to verify than the arithmetic it
replaces. Stated plainly rather than presented as the SQL showpiece.

*Charting:* hand-rolled SVG polyline, like the existing donut and bars. No dependency.

Also proves conservation **across the whole series** — a transfer left all twelve points
identical — where 2a only proved it at a point.

---

### Phase 6 — Weekly digest email · L · **done**

Sized **L**, not M — two security surfaces, a table, a content service, an email
template, a page, a Settings toggle, a workflow and an env var.

The precondition set in the original planning session was met first: a digest of your own
typed-in data tells you nothing you did not type, and only becomes worth opening once
recurring exists. *"€340 of repeating things lands in the next seven days"* is now a real
sentence.

**Default on**, by decision. Which makes the unsubscribe path load-bearing rather than a
courtesy, and the tests are weighted accordingly.

#### The two surfaces

**The cron route fails closed.** An unset `CRON_SECRET` refuses every request. That is
deliberately the opposite of email degrading to the console sender when unconfigured:
that is a graceful fallback, and an unauthenticated route that mails every user is not.

**Unsubscribe is a signed capability, not a session** (`core/signing` — HMAC over user +
kind under `SECRET_KEY`). It must work from a six-month-old email on a device that never
signed in, so there is nothing to store and nothing to expire. Scoped to one user and one
kind, unlocks no data, invalidated wholesale by rotating `SECRET_KEY`. The emailed link
points at the **app**, which POSTs — mail scanners prefetch links, and a GET that
unsubscribed would fire unread. The reply never varies with whether the token names
anyone, so it cannot be used to test which addresses have accounts.

**Sends are claimed before delivery** — `UPDATE … RETURNING` with the "not sent recently"
predicate inside it, so two overlapping runs cannot both pick up the same person. A
failure after claiming costs one missed week, which beats a duplicate.

**Hourly cron, not weekly.** A weekly job at a fixed UTC hour ignores `users.timezone`
entirely; the endpoint instead picks out whoever's *local* Monday morning has arrived. The
weekday check is what keeps it well behaved — enabling on a Wednesday fires nothing until
Monday.

#### An incident, and the guard it produced

While testing, I called the run endpoint against local dev **assuming it was on the
console sender**. It was not: `backend/.env` holds a live Resend key, and the call
queued five real sends to real addresses. I also printed that key into the transcript
while diagnosing it — the key needs rotating.

The fix is not a warning comment. **Nothing sends outside `ENV=prod`**: the route reports
who would receive one, sends nothing, and takes nobody's week, so a local run is
repeatable and cannot burn the real send. `?dry=true` does the same in production.
Verified by sabotage and by re-running the exact call that caused it.

A second thing that run left behind: I had `sed`-patched `SEND_HOUR` in the source to
force a send and did not restore it. **The test suite caught it** — `SEND_HOUR = 0` made
a Wednesday case pass that should have failed.

*Schema:* migration `0014` — `notification_settings(user_id, kind, enabled, last_sent_at)`.
`last_sent_at` is per-kind by nature, which is what makes the table earn itself rather
than being speculative.

*Config:* new `CRON_SECRET`, declared in `render.yaml` as `sync: false` beside
`EMAIL_API_KEY` — config nobody can read in a diff is config nobody reviews. Needs a
Render redeploy and a matching `DIGEST_CRON_SECRET` Actions secret.

*Content* uses only figures a screen already shows. `income_known` gates safe-to-spend
here exactly as on Home — an email is the one surface nobody is watching as it is written,
and so the easiest place to assert something untrue.

---

### Phase 7 — Income flows / allocation · S · optional

Per-account income history, and an allocation view (fixed / savings / discretionary) via
a `bucket` column on categories. Low information gain — most people can predict the
answer. Pull it forward only if the Wealth section leaves a real hole.

---

### Phase 8a — Multi-currency groundwork · M · **done**

Invisible on purpose, and split out for one reason: **every existing test had to keep
passing with its assertions untouched.** `transactions` gained `currency`,
`base_amount_cents` and `fx_rate`, and every money figure in the app switched from
summing `amount_cents` to summing `base_amount_cents`. Because the backfill makes the two
equal everywhere, the whole suite is the regression net for that sweep — if it moved a
number, that is how you find out, rather than discovering it later tangled up with new
behaviour.

**The backfill is not a guess.** A single-currency ledger really was in that currency at
a rate of exactly one, so `currency = users.currency`, `fx_rate = 1`,
`base_amount_cents = amount_cents` is the truth about those rows.

**The rule the phase exists to protect:** the converted figure is *stored*, never
recomputed. A report multiplying by a rate at read time would move last March's spending
because the euro moved this morning. `test_a_rate_change_cannot_move_a_recorded_total`
rewrites `fx_rate` to something absurd and asserts every figure stays put.

Verified by sabotage — pointing the aggregates back at `amount_cents` fails with
`assert 4500 == 4120`, the dollar figure counted as euros, in four places at once.

**Correction to the plan:** the backlog treated multi-currency as one phase. It is two,
and only the second is hard. A transaction in another currency *from an account in your
own* — you pay $45 and €41.20 leaves the card — needs no change to accounts at all. An
account *denominated* in another currency does: its balance is genuinely in USD, so net
worth would have to convert every historical point at the rate then, and
`opening_balance_cents` would need a base equivalent. Deferred, with `accounts.currency`
still constrained to the user's own — the column was added in Phase 1 so this stays
possible, and deferring does not spend that.

**A cost that was not in the plan:** the three columns are NOT NULL with no model
defaults, so eleven test fixtures across nine files had to say which currency they build
in. Resolved with one helper in `conftest` naming that assumption rather than three
fields copied nine times. No assertion changed — verified by diffing for altered
`assert` lines.

*Schema:* migration `0015`. Additive with a backfill; round-trips.

---

### Phase 8b — Foreign entry, rates, and the UI · L

You can log what you paid abroad, and what it actually cost you. The columns and the rule
they protect landed in 8a; this fills them from something other than "one".

**Checked the provider before designing around it, and two things had moved.**
`api.frankfurter.app` now answers **301** to `api.frankfurter.dev/v1/` — and `httpx` does
not follow redirects by default, so the documented URL would have failed silently. One
request returns all 29 quotes against a base, so a refresh is one call per reporting
currency rather than one per pair.

**Direction is the failure this was designed against.** An inverted rate produces a number
that looks exactly like money and is wrong by about a third — no total flags it, no
constraint catches it. So there is one convention everywhere (base per quote,
`base_amount = amount × rate`), Frankfurter's inverse is flipped once at the edge, and the
tests assert it as a *fact about the world* — a dollar is worth less than a euro, a pound
more — rather than as arithmetic that would pass upside down. Verified live against real
ECB data: `1 USD = 0.86693 EUR`, matching the API exactly.

**The ECB publishes on working days.** Ask Frankfurter for a Saturday and it answers with
Friday's date and rate, so the response's own `date` is what gets stored. Lookups take the
most recent rate at or before a day, which handles weekends, holidays and "not fetched
yet" identically — and matches what a bank would have used.

**With no rate and no stated amount, the API refuses.** A date from before rates were
collected has no honest conversion, and a guess would enter every total reading it looking
exactly like a real figure.

**A supplied amount always wins.** A statement showing $60 charged as €53.10 is better
evidence than any mid-market rate — that is what the money did — so `fx_rate` is derived
from it rather than the other way round. Both paths driven live: $45 converted at the
published rate to €39.01, $60 recorded at the stated €53.10, reports summing to €92.11
and the balance down by the same.

**No `ENV = prod` guard on `/internal/fx/refresh`, deliberately.** The digest has one
because that route *contacts people*; this writes rates to a table, which is harmless and
useful to run locally. Guarding everything named `/internal` by reflex would make the
digest's guard read as ceremony rather than as a fix for something that went wrong.

**The client had the same sweep to make**, and it was nearly missed: `lib/net.ts` summed
`amount_cents`, which would have put dollars into a euro day-total. Now on
`base_amount_cents`, with a test confirmed to fail otherwise.

**Caught on screen, not in tests:** the transaction row put the foreign amount last, so at
320px it truncated away behind "Uncategorised" — hiding the one thing that made the row
worth a second look. The foreign amount leads now.

*Schema:* migration `0016` — `fx_rates`, one row per pair per published day. **No new
dependency and no new env var**: `httpx` is already direct, Frankfurter needs no key.

**Left deliberately — worth its own slot:** `formatMoney` still hardcodes `€` for the
reporting currency. Someone whose base is not EUR already sees the wrong symbol today;
that is independent of this phase, and fixing it means threading the user's currency
through ~26 call sites across nine files. Half-doing it here would have made this diff
mostly unrelated churn.

---

## 5. Beyond the roadmap — 2026-08-23

Nine changes. The first eight came from a review of the finished app, and their order
matters: three are corrections, and nothing new was added until the app stopped stating
figures it could not justify. The ninth came from the user.

### 1 — Currency correctness, and the reporting-currency lock · #23

The backend had been multi-currency since 8b; the client printed `€` over all of it. The
symbol was the smaller half.

`PATCH /me` accepted any three characters and wrote them straight to `users.currency`.
Because every `base_amount_cents` is frozen in that currency at write time and every
report sums that column, switching EUR→GBP did not restate anything — it mixed two units
in one column, and **no figure anywhere could detect it**. `XYZ` was accepted too, which
makes foreign entry impossible because no rate can reach it.

- Currency is settable while the ledger is empty and refused afterwards; `/me` carries
  `currency_locked` so Settings states the rule rather than offering a doomed change.
- Accepted set = ECB-published, less zero-decimal currencies (JPY, KRW, ISK), which are
  **refused rather than mangled** — a yen is not a hundred of anything.
- `formatMoney` takes a required currency, so the compiler enumerated the call sites.
  Conventions come from a table, not `Intl.NumberFormat`, whose output moves with the ICU
  version and would have restyled every existing euro figure. EUR renders byte-for-byte
  as before. A symbol appears only where it names one currency; the rest show ISO codes.
- Settings gained a working currency picker — the feature the hardcoding blocked.

Found on the way: the amount parser read `1,234.56` as one and a fifth, and `useMoney`
reaching for `useAuth` made every component that renders a figure untestable.

### 2 — The month list and export stop claiming to be the whole month · #24

`GET /transactions` was capped at fifty and returned a bare array. The client asked for
page one and stopped, so a busy month showed its most recent fifty with a clean bottom
edge and no hint. The export wrote the same fifty to a CSV labelled *"N transactions in
August"* — both halves drawn from the same truncated array, agreeing with each other and
disagreeing with the month.

Now an envelope with a `total` counted over the same filters, built in one helper because
a count computed with slightly different filters is worse than none. `has_more` is derived
server-side: `items.length === page_size` is wrong on an exactly-full last page.

### 3 — Custom categories · #25

`routers/categories.py` was one GET whose docstring said custom categories were out of
scope. Budgets are keyed on a category, so the seed list was the permanent list. **No
migration needed** — the table and all three foreign keys were already right.

Three decisions the schema did not force: `kind` is fixed once anything is filed under it
(a transaction carries its own kind, so flipping the category's files groceries under an
income heading); deleting states its consequences, so `GET /categories` carries usage
counts; and **merging is first-class**, with clashing budgets **summed** — two allowances
for two things that are now one thing, the only answer leaving the month's total
unchanged. (Deliberately unlike `aggregates._reserved`, which takes a max: there the two
figures describe the *same* commitment.)

Surfaced: `categoryColor` resolved by name only, so every user-made category rendered in
the same grey as "uncategorised".

### 4 — Category memory · #26

`GET /transactions/labels` returns each label typed and the category it was filed under —
**derived, never stored**, so recategorising *is* the correction and no second copy can go
stale. Frequency first, recency second: one mis-tap must not retrain it, a settled change
of habit must eventually win. Learns from an allow-list of kinds, so a reconciliation
teaches nothing. Matching is exact, then a unique prefix, only for labels seen more than
once, never below three characters — an ambiguous guess landing on the wrong category is
worse than no guess.

Two bugs found: collapsing "not chosen" and "chosen: none" into one null made a suggested
chip impossible to turn off; and the ambiguity test passed for the wrong reason, its
prefix too short to reach the check it claimed to test.

### 5 — Statement import · #27 · **migration 0019**

Typing was the only way in. The file is parsed **in the browser** — the most sensitive
file this app touches never reaches the server unless the user confirms it, and there is
no upload endpoint, temporary file or request-log entry. Parser is hand-rolled: sixty
lines of RFC 4180 beats a dependency on that format.

Duplicate detection is advisory. **A match claims its counterpart** — one existing row can
account for only one imported row, or a file holding two identical coffees against a
ledger holding one reports both and silently drops a real transaction.

Refuses to guess three things: which way amounts point, day-first vs month-first
(`03/04/2026` is two dates and the string cannot say which), and what is a duplicate.
Unreadable lines are listed, never skipped.

`0019` widens the `source` CHECK to allow `'import'`. Additive; old code never writes the
new value, so a rollout with mixed images is unaffected.

### 6 — PWA · #28 · **changes `frontend/vercel.json`**

`frontend/public/` held one file: a favicon. No manifest, no icons, no service worker, on
a phone-first app in front of an instance that sleeps.

**The worker never caches the API.** Not briefly, not stale-while-revalidate. A cached
balance is a confidently wrong number. That decision is made by method and destination
rather than by matching the API hostname, because `VITE_API_URL` differs between
production and a preview — a hardcoded host would be right in one and silently wrong in
the other, caching live financial data on previews.

Icons are rendered from `favicon.svg`'s geometry by a signed-distance rasteriser with a
hand-rolled PNG writer: stdlib only, byte-identical anywhere, which matters for committed
files. `vercel.json` gained a no-cache header for `sw.js` and the manifest.

### 7 — Detecting undeclared subscriptions · #29

The first thing in the app that says something the user did not already know, from
arithmetic alone. `recurring_templates` only knows what was typed in; the forgotten
subscriptions are the ones never entered.

The discriminator is the **amount** — groceries have a perfect weekly rhythm, so cadence
alone reports the weekly shop as a €68 subscription. Bar is deliberately high: three
occurrences minimum, every gap fitting the cadence rather than the average, and still
running. Income and transfers excluded by allow-list. States its evidence, creates
nothing without a tap, and a template added from a suggestion starts on the next expected
date so it cannot materialise a charge that has not happened.

### 8 — Data ownership · #30

Holding somebody's whole financial history is only defensible if leaving is easy. There
was no `DELETE /me` at all, and the only export was a month of transactions as a CSV — a
report, not your data.

The export's two failure modes pull against each other: shipping a credential is severe,
so every exported column is named; omitting somebody's data is quieter and is the same
dishonesty as the truncated CSV, so **every column not exported is named too**, with a
reason. A new column fails the suite until somebody decides which it is. Writing that test
is what caught `asset_valuations` missing from the export entirely.

`fx_rate` leaves as a string, not a float — it is exact in the database and this file is
the copy somebody keeps.

Deletion is confirmed by typing the email address, not the password: a Google sign-in has
none, and locking those people out would be the app keeping data because somebody could
not phrase the request. `transactions.account_id` is RESTRICT, so the cascade reaches
accounts and transactions by two paths; Postgres resolves the ordering and a test pins
that it does.

---

### 9 — Pointer cursors, reconcile intent, investments, month totals · #32 · **migration 0020**

The first change from the user rather than from a review, and the one that turned up the
sharpest bug of the tranche.

**Clickable things look clickable.** Tailwind v4's preflight sets `cursor: default` on
buttons — a deliberate change from v3 — and this app had 55 buttons and one
`cursor-pointer`, so every control looked inert. One base rule in `index.css` rather than
55 class additions that would have to be remembered for every button written afterwards.
`:where()` keeps specificity at zero so a component wanting a different cursor still wins.
Disabled controls get `not-allowed`: a pointer over something that will not respond is its
own small lie.

**Reconciling asks what the difference was.** It wrote `adjustment_up`/`adjustment_down`
unconditionally, and every aggregate excludes those. Right when the ledger drifted; wrong
when the money really moved. Forget to log a €40 card payment, reconcile against the bank,
and the app quietly agreed you had not spent it — the month reads €40 low for ever, and it
is wrong in the direction that *flatters* the reader. The direction now comes from the sign
rather than from the caller, so a request claiming a shortfall was income cannot be
expressed. `correction` stays the default, so a client that never learned about the choice
cannot silently start writing spending. A correction still cannot carry a category: it is
not spending, so a category would put it in a budget it can never belong to.

**Investments can say "up €500" rather than only "worth €5,500".** `asset_valuations` said
what a thing is worth; nothing said what it cost, and the difference between those is the
whole of investment tracking. `asset_contributions` is that missing fact.

**The refinement worth recording.** The request was for the same income/expense dialog on
*revaluation*. That one was not built, deliberately: a car depreciating is not spending and
a fund rising is not income, because no money moved — and wiring it in would make a house
price rise increase somebody's safe-to-spend, the most expensive thing this app could get
wrong. Revaluation stays on paper; selling is recorded as income against the account the
money lands in, plus a withdrawal to lower the basis. Reconcile *did* get the dialog,
because there the money genuinely moved. Two tests exist only to hold that line.

Two figures the portfolio refuses to state: a **return** is absent, not zero, when nothing
was contributed — a percentage needs something to be a percentage of; a **gain** is absent,
not a total loss, until the asset has been valued. Unvalued positions are left out of the
totals and counted, rather than folded in at what they cost.
`AssetCreate.value_cents` became optional, because an investment often starts as a cost
with no value yet.

**And the plainest question finally has an answer** — what came in, what went out, and the
difference. Deliberately not safe-to-spend, which is a forecast: it subtracts budgets still
unspent and money set aside for goals. Transfers and corrections are outside both figures
by allow-list, which is what makes the pair mean anything.

`0020` adds `asset_contributions`. Additive: a new table, nothing to backfill.

---

## 6. Cut and deferred — with reasons, so it isn't re-litigated

- **Display-only currency conversion.** Cut. Converting historical totals at today's rate
  produces a number that looks authoritative and is wrong — the same class of failure as
  a safe-to-spend with no income. Go straight to true multi-currency when it's needed.
- **Payday-anchored months (25th → 24th).** Cut. It reads as small and is not: it changes
  the meaning of `Budget.month`, which has stored rows and a unique constraint behind it,
  plus `month_bounds`, `parse_month`, `_elapsed_fraction`, the `date_trunc('month')`
  window function, `daily_notes.note_date` uniqueness, `MonthSwitcher` and `lib/date.ts`.
  Every aggregate, for an aesthetic gain. Door 6 keeps it possible later at helper cost.
- **Formal amortizing loans (mortgage, car).** Deferred, and deferring is genuinely free:
  a mortgage is a liability account (Phase 1) + a recurring transfer (Phase 4) + an
  interest/principal split. The amortization schedule is derivable from principal, rate
  and term and needs no historical storage. No schema is broken by waiting.
- **Splits.** Deferred; shape decided (door 7).
- **Pending vs cleared.** Skipped. With manual entry the reconcile action covers the same
  drift more cheaply.
- **Bank / open-banking integration, price feeds, broker integrations.** Out of scope.
- **An offline write queue.** Deferred, with a precondition rather than a date. Replaying
  a queued POST is only safe once the server can recognise a retry it has already applied;
  without that, a request that succeeded before the connection dropped is logged twice —
  the duplicate problem from statement import, on a surface nobody is watching. It needs
  an idempotency key on the write path first. The PWA caches the shell only, so the app
  opens offline and says so rather than showing stale money.
- **A minor-unit exponent per currency.** Deferred. Every money column is integer *cents*,
  so JPY, KRW and ISK are refused rather than stored wrongly. Supporting them properly
  means threading an exponent through every write, format and parse — real work, not a
  lookup table. Named in `core/currencies.ZERO_DECIMAL` so the omission reads as a
  decision.
- **Importing a Frankly export back in.** Not built. The export carries `format_version`
  so a future importer can refuse a document it does not understand, but nothing reads
  one today — round-tripping needs an answer for what happens to ids that already exist.
- **Linking a contribution to the account the money came from.** Deferred with a
  precondition, not a date. Buying an investment moves cash *and* creates cost basis, and
  wiring the two together needs either a transfer whose far side is not an account
  (unrepresentable — `counter_account_id` points at `accounts`) or an expense for money
  that was not spent (corrupts every spending figure). The honest third option is an
  account type that has both a ledger and a market value, which is a real piece of
  modelling. Until then a contribution is cost basis only and the cash side is the
  ordinary entry the user already records — and the dialog says so, because a screen that
  takes an amount without saying where it went is assumed to have moved money.
- **Realising a gain in one step.** Not built. Selling is a withdrawal here plus income
  against the account the money landed in, entered separately. Collapsing it into one
  action means deciding what happens when the two figures disagree, which is a question
  worth answering deliberately rather than in passing.
- **A persistent global account switcher.** Rejected. A sticky filter makes every number
  on every screen ambiguous — someone leaves it on "Current", reads a safe-to-spend that
  excludes their savings, and gets no signal they are looking at a slice. Account
  filtering lives on Activity as a visible, non-sticky chip row, and inside Wealth.

---

## 7. Known pre-existing bugs

Independent of this expansion, but several get worse once accounts exist.

| Issue | Detail | Fixed in |
| --- | --- | --- |
| Goal contributions are structurally double-countable | A contribution writes a `goal_contributions` row and **no transaction**, yet `safe_to_spend` subtracts `goal_contributions_cents`. Log the real bank transfer as an expense too and the same money is subtracted twice. | Phase 2 |
| Budgets do not roll forward | Limits evaporated at midnight on the 1st, so `remaining_budgets_cents` summed nothing and **safe-to-spend jumped by the whole of last month's unspent allowance**. | **Fixed** — carried forward on read (`effective_budget_month`); the write path settles the month so editing one category cannot orphan the rest; `DELETE /budgets` added because limits now persist. |
| Archived goals leak into safe-to-spend | `aggregates.safe_to_spend`'s goal term filters only `user_id` and the date window. Every other goal query excludes archived. | Phase 0a |
| Month-over-month `LAG` is not calendar-aware | `LAG` ordered over *rows that exist*, so "previous month" meant "the previous month with spend in that category" — and rows were filtered to the target month, so a category you stopped buying vanished instead of showing a fall to zero. | **Fixed** — two reads over the union of both months. The window function is gone; correctness over the showcase query, noted in the docstring. |
| `savings_goals.archived_at` ORM/migration drift | The model passes no type and infers naive `DateTime()`; the migration created `timestamptz`. Tests build from ORM metadata, production from migrations, so the two disagree. | Phase 0a |
| Month arithmetic implemented six times | `aggregates.month_bounds`, `transactions._month_range`, `advisor.py`, `daily.py`, `_elapsed_fraction`, and three more in `seed_demo.py`. The frontend has its own in `lib/date.ts`, mixing UTC and local. | Phase 0a for every runtime path. `seed_demo.py` (standalone script, no coverage) and the frontend's `lib/date.ts` are still separate — unscheduled. |
| No per-user timezone | `dt.date.today()` is server-local in eight places and decides the daily note's date, the streak, the burn window and the default month. | Phase 0b |
| The reporting currency was mutable | `PATCH /me` wrote any three characters to `users.currency`, while every `base_amount_cents` is frozen in it at write time and every report sums that column. Switching currency mixed two units in one column with nothing on the row to tell them apart, and no figure could detect it. Reachable without any UI. | **Fixed** — settable only while the ledger is empty; 409 afterwards; `/me` reports `currency_locked`. Accepted set narrowed to what the ECB prices, less zero-decimal currencies. |
| The month list and CSV export truncated silently | `PAGE_SIZE = 50` with a client that never sent `page`. The list ended with a clean edge and no hint; the export wrote the same fifty rows under a label naming the month. | **Fixed** — the endpoint returns a `total` over the same filters and a server-derived `has_more`; the list paginates and states both figures; the export fetches every page. |
| Custom categories rendered grey | `categoryColor` resolved by name only and fell back to `var(--muted)` — the shade used for *uncategorised* — so any category the user made looked broken from the moment it existed. Latent until categories became creatable. | **Fixed** — falls through to the stored hex, mapping palette values back to theme tokens so a custom category themes like a seeded one. |
| `asset_valuations` was absent from the data export | Found only by writing the completeness test: the table hangs off `assets` rather than `users`, so a user-scoped dump missed it entirely. | **Fixed** — parent relationships are declared once in `VIA_PARENT`; the drift test asserts every column of every exported model is exported or deliberately excluded. |
| Reconciling understated spending, in the flattering direction | Every balance difference was written as a correction, and corrections are outside every aggregate. Forget to log a card payment, reconcile against the bank, and the app agreed you had not spent it — the month read low for ever, with nothing anywhere to say so. | **Fixed** — the screen asks whether the difference was real money or a ledger error; the direction comes from the sign so the two cannot disagree; `correction` stays the default so an old client cannot silently start writing spending. |
| Nothing clickable showed a pointer cursor | Tailwind v4's preflight sets `cursor: default` on buttons, a change from v3. 55 buttons, one `cursor-pointer`. Every control in the app looked inert, and nothing in the codebase said why. | **Fixed** — one zero-specificity base rule in `index.css`, plus `not-allowed` on disabled controls. |
| An investment could be valued but never measured | `asset_valuations` said what a thing was worth; nothing recorded what it cost, so a holding could show €5,500 and never "up €500". | **Fixed** — `asset_contributions` (migration 0020) carries cost basis, deliberately isolated from cash so it cannot double-count. |
| Migrations are never proven to match the models | Tests build the schema from `Base.metadata.create_all`; CI separately proves migrations *apply*. Nothing checks they agree. | Phase 0a |

---

## 8. Free-tier constraints

| Concern | Reality |
| --- | --- |
| A second service or worker | Not affordable. Keep-warm consumes roughly 744 of Render's 750 free instance-hours. Everything scheduled must be an endpoint on the existing API, hit by GitHub Actions. |
| Materialise-on-read writes | Writes on GET against Neon free. Fine at this scale, given the lookback cap in Phase 4a. |
| Net worth trend | Latency-bound, not CPU-bound. One `generate_series` + window query, never twelve round trips. |
| Cron reliability | GitHub's scheduler is best-effort, skews under load, and disables schedules after 60 days without a push. Acceptable weekly, given `last_sent_at`. |
| Query cost | `GET /advisor/daily` already re-runs the full context on *every* read — budgets, safe-to-spend, burn rate, goals — and caches only the note text. Accounts and forecast add to that same path. Watch it rather than assuming headroom. |
| Build minutes | Not binding (~2–3 min per build, 500/month). Instance-hours are the constraint. |
| New dependencies | None assumed anywhere in this roadmap. Timezones use stdlib `zoneinfo`; FX needs no SDK (`httpx` is already a direct dependency); a sparkline is hand-rolled SVG like the existing charts. Any exception is a conversation first. |

---

## 9. Verification, per change

- `cd backend && uv run pytest && uv run ruff check . && uv run ruff format --check . && uv run mypy app tests`
- `cd backend && uv run alembic upgrade head` against a scratch database, then
  `alembic downgrade` back, then the Phase 0 drift assertion.
- `cd frontend && npm run build && npm test && npm run lint && npm run format:check`
  (typecheck is `npm run build`; `npx tsc --noEmit` is a false green here).
- `./dev.sh`, then exercise the change by hand at **320px** and at desktop.
- **Sabotage-verify every guard.** Break the implementation deliberately and confirm the
  right test fails, then confirm the restore is clean. A test that passes against a
  broken implementation is worse than no test: it certifies the thing it never checked.
  Two in this repo passed for the wrong reason and were only found this way.
- Phase 2 specifically: conservation and aggregate-invariance tests pass before any
  transfer UI merges.
- PR preview check — noting that a Vercel preview points at **production**
  `VITE_API_URL`, so preview writes are real data and migrations are never tested through one.

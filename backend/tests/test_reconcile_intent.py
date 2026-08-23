"""A balance difference is two different events, and they must not land in the same place.

Reconciling wrote `adjustment_up`/`adjustment_down` unconditionally, and every aggregate
excludes those by allow-list. That is exactly right when the ledger drifted — a mistyped
amount, a row entered twice. No money moved, so nothing should count.

It is wrong when the difference *was* money. Forget to log a €40 card payment, reconcile
against the bank, and the app quietly agreed you had not spent it. The month reads €40
low, for ever, with nothing anywhere to say so — and it is wrong in the direction that
flatters the reader, which is the worst direction to be wrong.

So the caller says which. `correction` keeps the old behaviour and is still the default,
so a client that never learned about the choice cannot silently start writing spending.
`real` writes an ordinary expense or income, derived from the sign rather than stated
separately: asking for both a treatment *and* a direction would let them disagree, and a
request claiming a shortfall was income is a state worth making unrepresentable.
"""

from __future__ import annotations

import datetime as dt

from fastapi.testclient import TestClient
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import Transaction, User
from app.services.aggregates import month_totals, safe_to_spend, spend_by_category
from tests.conftest import create_account

JUNE = "2026-06-01"
JUNE_START = dt.date(2026, 6, 1)


def _h(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


def _user(db: Session, email: str) -> User:
    user = db.scalar(select(User).where(User.email == email))
    assert user is not None
    return user


def _account(client: TestClient, token: str, opening: int = 100_000, name: str = "Current") -> str:
    made = client.post(
        "/accounts",
        headers=_h(token),
        json={
            "name": name,
            "type": "current",
            "opening_balance_cents": opening,
            "opened_on": JUNE,
        },
    )
    assert made.status_code == 201, made.text
    return str(made.json()["id"])


def _reconcile(client: TestClient, token: str, account: str, **body: object) -> dict[str, object]:
    res = client.post(
        f"/accounts/{account}/reconcile",
        headers=_h(token),
        json={"occurred_on": JUNE, **body},
    )
    assert res.status_code == 200, res.text
    return dict(res.json())


def _rows(db: Session, user: User) -> list[Transaction]:
    return list(db.scalars(select(Transaction).where(Transaction.user_id == user.id)))


# --- correction: the old behaviour, still the default ------------------------


def test_a_correction_moves_the_balance_and_counts_as_nothing(
    client: TestClient, db: Session
) -> None:
    """The ledger drifted. No money moved, so no spending figure may notice."""
    token = create_account(client, "corr@example.com")
    user = _user(db, "corr@example.com")
    account = _account(client, token)

    out = _reconcile(client, token, account, actual_balance_cents=95_000, treatment="correction")
    assert out["balance_cents"] == 95_000

    row = _rows(db, user)[0]
    assert row.kind == "adjustment_down"
    assert row.category_id is None
    assert month_totals(db, user.id, JUNE_START).spent_cents == 0


def test_correction_is_still_the_default(client: TestClient, db: Session) -> None:
    """A client that never learned about the choice must not start writing spending."""
    token = create_account(client, "default@example.com")
    user = _user(db, "default@example.com")
    account = _account(client, token)

    _reconcile(client, token, account, actual_balance_cents=95_000)
    assert _rows(db, user)[0].kind == "adjustment_down"


# --- real: the gap this fixes ------------------------------------------------


def test_a_shortfall_that_was_really_spent_counts_as_spending(
    client: TestClient, db: Session
) -> None:
    """The bug. Forget a €50 card payment, reconcile, and the month must not read low."""
    token = create_account(client, "spent@example.com")
    user = _user(db, "spent@example.com")
    account = _account(client, token)

    _reconcile(client, token, account, actual_balance_cents=95_000, treatment="real")

    row = _rows(db, user)[0]
    assert row.kind == "expense"
    assert row.amount_cents == 5_000
    assert row.source == "reconcile", "provenance survives — this was not typed by hand"
    assert month_totals(db, user.id, JUNE_START).spent_cents == 5_000


def test_a_surplus_that_was_really_income_counts_as_income(client: TestClient, db: Session) -> None:
    """Interest, a refund, a transfer in — the balance is up because money arrived."""
    token = create_account(client, "earned@example.com")
    user = _user(db, "earned@example.com")
    account = _account(client, token)

    _reconcile(client, token, account, actual_balance_cents=105_000, treatment="real")

    row = _rows(db, user)[0]
    assert row.kind == "income"
    assert row.amount_cents == 5_000
    totals = month_totals(db, user.id, JUNE_START)
    assert (totals.income_cents, totals.spent_cents) == (5_000, 0)


def test_the_direction_comes_from_the_sign_rather_than_the_caller(
    client: TestClient, db: Session
) -> None:
    """Asking for a treatment *and* a direction would let the two disagree.

    A request claiming a shortfall was income is a state worth making unrepresentable
    rather than validating, so `real` only ever means "whichever way the money went".
    """
    token = create_account(client, "sign@example.com")
    user = _user(db, "sign@example.com")
    account = _account(client, token)

    _reconcile(client, token, account, actual_balance_cents=90_000, treatment="real")
    _reconcile(client, token, account, actual_balance_cents=110_000, treatment="real")

    kinds = sorted(r.kind for r in _rows(db, user))
    assert kinds == ["expense", "income"]


def test_real_spending_can_be_filed_in_a_category(client: TestClient, db: Session) -> None:
    """Money that turns out to have been spent belongs where the rest of it is."""
    token = create_account(client, "cat@example.com")
    user = _user(db, "cat@example.com")
    account = _account(client, token)
    groceries = next(
        c for c in client.get("/categories", headers=_h(token)).json() if c["name"] == "Groceries"
    )

    _reconcile(
        client,
        token,
        account,
        actual_balance_cents=95_000,
        treatment="real",
        category_id=groceries["id"],
        description="Shop I forgot",
    )

    row = _rows(db, user)[0]
    assert str(row.category_id) == groceries["id"]
    assert row.description == "Shop I forgot"
    spend = {r.category_name: r.spent_cents for r in spend_by_category(db, user.id, JUNE_START)}
    assert spend["Groceries"] == 5_000


def test_a_correction_cannot_be_filed_in_a_category(client: TestClient, db: Session) -> None:
    """It is not spending, so a category would put it in a budget it can never belong to."""
    token = create_account(client, "nocat@example.com")
    user = _user(db, "nocat@example.com")
    account = _account(client, token)
    groceries = client.get("/categories", headers=_h(token)).json()[0]

    res = client.post(
        f"/accounts/{account}/reconcile",
        headers=_h(token),
        json={
            "actual_balance_cents": 95_000,
            "treatment": "correction",
            "category_id": groceries["id"],
        },
    )
    assert res.status_code == 422, res.text
    assert _rows(db, user) == []


def test_someone_elses_category_is_refused(client: TestClient) -> None:
    alice = create_account(client, "alice-rec@example.com")
    bob = create_account(client, "bob-rec@example.com")
    hers = client.get("/categories", headers=_h(alice)).json()[0]["id"]
    account = _account(client, bob)

    res = client.post(
        f"/accounts/{account}/reconcile",
        headers=_h(bob),
        json={"actual_balance_cents": 95_000, "treatment": "real", "category_id": hers},
    )
    assert res.status_code == 422, res.text


# --- what both have in common ------------------------------------------------


def test_either_way_the_balance_ends_up_where_the_bank_says(
    client: TestClient, db: Session
) -> None:
    """The point of reconciling. Both treatments have to agree on that much."""
    token = create_account(client, "both@example.com")
    # A separate account per treatment: names are unique per user, and reconciling the
    # same one twice would compare against a balance the first pass already moved.
    for treatment, expected in (("correction", 88_000), ("real", 77_000)):
        account = _account(client, token, name=f"Current {treatment}")
        out = _reconcile(client, token, account, actual_balance_cents=expected, treatment=treatment)
        assert out["balance_cents"] == expected


def test_no_difference_writes_nothing_whatever_the_treatment(
    client: TestClient, db: Session
) -> None:
    """A correction of nothing is not worth a line in somebody's history."""
    token = create_account(client, "same@example.com")
    user = _user(db, "same@example.com")
    account = _account(client, token)

    _reconcile(client, token, account, actual_balance_cents=100_000, treatment="real")
    assert _rows(db, user) == []


def test_a_correction_still_leaves_safe_to_spend_alone(client: TestClient, db: Session) -> None:
    """The invariant this change had to preserve, asserted directly.

    Widening reconcile to write spending must not have widened it to write *corrections*
    that count — that is the whole reason adjustments are outside every aggregate.
    """
    token = create_account(client, "sts@example.com")
    user = _user(db, "sts@example.com")
    client.patch("/me", headers=_h(token), json={"monthly_income_cents": 300_000})
    account = _account(client, token)
    db.refresh(user)

    before = safe_to_spend(db, user.id, 300_000, JUNE_START, today=dt.date(2026, 6, 15))
    _reconcile(client, token, account, actual_balance_cents=50_000, treatment="correction")
    after = safe_to_spend(db, user.id, 300_000, JUNE_START, today=dt.date(2026, 6, 15))
    assert after.safe_to_spend_cents == before.safe_to_spend_cents

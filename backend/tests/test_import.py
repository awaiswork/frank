"""Bringing a bank statement in without doubling the ledger.

Manual entry was the only way in, which meant a month of catching up was a month of
typing. The risk a statement brings is the opposite of the risk typing brings: not
forgetting things, but entering them twice.

Two decisions are load-bearing here, and both are about refusing to be clever.

**Duplicate detection is advisory, never enforced.** Re-importing an overlapping
statement is the normal way a ledger gets doubled, so it has to be caught. But two
identical coffees on the same day is also a real thing that really happens, and a unique
constraint would make the second one *unrepresentable* — refusing honest data to prevent
a mistake. So matches are reported, skipped by default, and importable anyway by index.

**A match claims its counterpart.** One existing transaction can only account for one
imported row. Without that, a file holding two identical coffees against a ledger holding
one reports both as duplicates and silently drops a real transaction — a bug that hides
inside a feature whose whole job is to not lose anything.

The dry run mirrors `/internal/digest/run`: the only honest way to confirm a bulk write
is to show what it would do first.
"""

from __future__ import annotations

import datetime as dt
import uuid

from fastapi.testclient import TestClient
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import Category, Transaction, User
from app.schemas import IMPORT_MAX_ROWS
from tests.conftest import create_account

JUNE = "2026-06-01"


def _h(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


def _user(db: Session, email: str) -> User:
    user = db.scalar(select(User).where(User.email == email))
    assert user is not None
    return user


def _account(client: TestClient, token: str, name: str = "Current") -> str:
    made = client.post(
        "/accounts",
        headers=_h(token),
        json={"name": name, "type": "current", "opening_balance_cents": 0, "opened_on": JUNE},
    )
    assert made.status_code == 201, made.text
    return str(made.json()["id"])


def _row(
    *, on: str = JUNE, cents: int = 1200, description: str = "Card payment", **kw: object
) -> dict[str, object]:
    return {"occurred_on": on, "amount_cents": cents, "description": description, **kw}


def _post(
    client: TestClient,
    token: str,
    account_id: str | None,
    rows: list[dict[str, object]],
    **kw: object,
) -> dict[str, object]:
    query = "?dry=true" if kw.pop("dry", False) else ""
    body: dict[str, object] = {"rows": rows, "account_id": account_id, **kw}
    res = client.post(f"/transactions/import{query}", headers=_h(token), json=body)
    assert res.status_code == 200, res.text
    return dict(res.json())


def _duplicates(result: dict[str, object]) -> list[dict[str, object]]:
    """Narrow the JSON body's `duplicates`, which is `object` to the type checker."""
    found = result["duplicates"]
    assert isinstance(found, list)
    return found


def _rows(db: Session, user: User) -> list[Transaction]:
    return list(
        db.scalars(
            select(Transaction)
            .where(Transaction.user_id == user.id)
            .order_by(Transaction.created_at)
        ).all()
    )


# --- the happy path ----------------------------------------------------------


def test_a_statement_becomes_transactions(client: TestClient, db: Session) -> None:
    token = create_account(client, "import@example.com")
    account = _account(client, token)
    result = _post(
        client,
        token,
        account,
        [
            _row(description="Tesco", cents=4210),
            _row(description="Rent", cents=95000, on="2026-06-02", kind="expense"),
            _row(description="Salary", cents=300000, on="2026-06-03", kind="income"),
        ],
    )
    assert (result["imported"], result["skipped"]) == (3, 0)

    rows = _rows(db, _user(db, "import@example.com"))
    assert len(rows) == 3
    assert {r.kind for r in rows} == {"expense", "income"}
    assert all(str(r.account_id) == account for r in rows)
    # Provenance: these were not typed, and later they may need finding.
    assert {r.source for r in rows} == {"import"}
    # Base amounts are filled in like any other write path, not left to a default.
    assert all(r.base_amount_cents == r.amount_cents and r.currency == "EUR" for r in rows)


def test_a_dry_run_writes_nothing_and_says_what_it_would_do(
    client: TestClient, db: Session
) -> None:
    """The same guarantee `/internal/digest/run` gives, for the same reason."""
    token = create_account(client, "dry@example.com")
    account = _account(client, token)
    result = _post(client, token, account, [_row(), _row(on="2026-06-02")], dry=True)

    assert result == {"imported": 2, "skipped": 0, "duplicates": [], "dry": True}
    assert _rows(db, _user(db, "dry@example.com")) == []


def test_a_category_can_be_assigned_per_row(client: TestClient, db: Session) -> None:
    token = create_account(client, "cat-import@example.com")
    user = _user(db, "cat-import@example.com")
    account = _account(client, token)
    groceries = db.scalar(
        select(Category).where(Category.user_id == user.id, Category.name == "Groceries")
    )
    assert groceries is not None

    _post(client, token, account, [_row(category_id=str(groceries.id))])
    assert _rows(db, user)[0].category_id == groceries.id


# --- duplicates --------------------------------------------------------------


def test_importing_the_same_statement_twice_does_not_double_the_ledger(
    client: TestClient, db: Session
) -> None:
    """The failure this exists to prevent."""
    token = create_account(client, "twice@example.com")
    user = _user(db, "twice@example.com")
    account = _account(client, token)
    rows = [_row(description="Tesco", cents=4210), _row(description="Rent", cents=95000)]

    first = _post(client, token, account, rows)
    assert first["imported"] == 2

    second = _post(client, token, account, rows)
    assert (second["imported"], second["skipped"]) == (0, 2)
    assert len(_duplicates(second)) == 2
    assert len(_rows(db, user)) == 2, "the second import doubled the ledger"


def test_a_match_reports_what_it_matched(client: TestClient) -> None:
    """Skipping silently would be its own kind of dishonesty — say what and why."""
    token = create_account(client, "report@example.com")
    account = _account(client, token)
    _post(client, token, account, [_row(description="Typed by hand", cents=4210)])

    again = _post(client, token, account, [_row(description="TESCO STORES 3411", cents=4210)])
    match = _duplicates(again)[0]
    assert match["index"] == 0
    assert match["existing_description"] == "Typed by hand"
    assert match["amount_cents"] == 4210


def test_a_duplicate_can_be_imported_anyway(client: TestClient, db: Session) -> None:
    """Two identical coffees on one day is real. The app points, it does not refuse."""
    token = create_account(client, "anyway@example.com")
    user = _user(db, "anyway@example.com")
    account = _account(client, token)
    _post(client, token, account, [_row(description="Coffee", cents=320)])

    forced = _post(
        client,
        token,
        account,
        [_row(description="Coffee", cents=320)],
        allow_duplicates=[0],
    )
    assert (forced["imported"], forced["skipped"]) == (1, 0)
    assert len(_rows(db, user)) == 2


def test_one_existing_row_cannot_account_for_two_imported_ones(
    client: TestClient, db: Session
) -> None:
    """The subtle one: a claimed match must not be claimed again.

    The ledger holds one coffee; the file holds two. Exactly one is a duplicate. Matching
    without claiming reports both, and the second real coffee is silently dropped by a
    feature whose entire job is not to lose anything.
    """
    token = create_account(client, "claim@example.com")
    user = _user(db, "claim@example.com")
    account = _account(client, token)
    _post(client, token, account, [_row(description="Coffee", cents=320)])

    result = _post(
        client,
        token,
        account,
        [_row(description="Coffee", cents=320), _row(description="Coffee", cents=320)],
    )
    assert (result["imported"], result["skipped"]) == (1, 1)
    assert len(_duplicates(result)) == 1
    assert len(_rows(db, user)) == 2


def test_the_same_amount_on_a_different_day_is_not_a_duplicate(
    client: TestClient, db: Session
) -> None:
    token = create_account(client, "day@example.com")
    user = _user(db, "day@example.com")
    account = _account(client, token)
    _post(client, token, account, [_row(cents=320, on="2026-06-01")])

    result = _post(client, token, account, [_row(cents=320, on="2026-06-02")])
    assert (result["imported"], result["skipped"]) == (1, 0)
    assert len(_rows(db, user)) == 2


def test_the_same_line_against_a_different_account_is_not_a_duplicate(
    client: TestClient, db: Session
) -> None:
    """Two accounts really can be charged the same amount on the same day."""
    token = create_account(client, "acct@example.com")
    user = _user(db, "acct@example.com")
    current = _account(client, token, "Current")
    savings = _account(client, token, "Savings")
    _post(client, token, current, [_row(cents=320)])

    result = _post(client, token, savings, [_row(cents=320)])
    assert (result["imported"], result["skipped"]) == (1, 0)
    assert len(_rows(db, user)) == 2


def test_matching_ignores_the_description(client: TestClient) -> None:
    """Banks rewrite their own text between exports.

    Requiring the description to agree would miss exactly the re-import this catches.
    """
    token = create_account(client, "text@example.com")
    account = _account(client, token)
    _post(client, token, account, [_row(description="CARD PAYMENT TO TESCO", cents=4210)])

    again = _post(client, token, account, [_row(description="Tesco Stores 3411", cents=4210)])
    assert again["skipped"] == 1


def test_a_transfer_in_the_ledger_is_never_matched_against(client: TestClient, db: Session) -> None:
    """Allow-list, like every other kind filter here.

    A transfer out of this account for the same amount on the same day is a different
    event from a card payment, and treating it as the same one would silently drop the
    statement line.
    """
    token = create_account(client, "xfer@example.com")
    user = _user(db, "xfer@example.com")
    current = _account(client, token, "Current")
    savings = _account(client, token, "Savings")
    moved = client.post(
        "/transactions",
        headers=_h(token),
        json={
            "kind": "transfer",
            "amount_cents": 5000,
            "description": "To savings",
            "occurred_on": JUNE,
            "account_id": current,
            "counter_account_id": savings,
        },
    )
    assert moved.status_code == 201, moved.text

    result = _post(client, token, current, [_row(cents=5000, description="Card payment")])
    assert (result["imported"], result["skipped"]) == (1, 0)
    assert len(_rows(db, user)) == 2


# --- guards ------------------------------------------------------------------


def test_someone_elses_account_is_refused(client: TestClient, db: Session) -> None:
    """Otherwise this is a route for writing rows into a stranger's ledger.

    422 rather than 404 because that is what `_require_owned_account` already answers on
    the create path, and this shares the helper. A second status for the same refusal
    would be a difference with no meaning behind it.
    """
    alice = create_account(client, "alice-imp@example.com")
    bob = create_account(client, "bob-imp@example.com")
    hers = _account(client, alice)

    res = client.post(
        "/transactions/import",
        headers=_h(bob),
        json={"rows": [_row()], "account_id": hers},
    )
    assert res.status_code == 422, res.text
    assert _rows(db, _user(db, "alice-imp@example.com")) == []


def test_someone_elses_category_is_refused(client: TestClient) -> None:
    alice = create_account(client, "alice-impc@example.com")
    bob = create_account(client, "bob-impc@example.com")
    hers = client.get("/categories", headers=_h(alice)).json()[0]["id"]

    res = client.post(
        "/transactions/import",
        headers=_h(bob),
        json={"rows": [_row(category_id=hers)], "account_id": None},
    )
    assert res.status_code == 422, res.text


def test_a_row_has_to_be_a_transaction(client: TestClient) -> None:
    """Amounts stay positive magnitudes here as everywhere — direction is the kind."""
    token = create_account(client, "shape@example.com")
    for bad in (
        {"occurred_on": JUNE, "amount_cents": 0, "description": "Nothing"},
        {"occurred_on": JUNE, "amount_cents": -500, "description": "Negative"},
        {"occurred_on": JUNE, "amount_cents": 500, "description": ""},
        # A transfer needs two accounts and one statement line only shows one, so the
        # kind cannot even be expressed here.
        {"occurred_on": JUNE, "amount_cents": 500, "description": "Move", "kind": "transfer"},
        {"occurred_on": JUNE, "amount_cents": 500, "description": "Fix", "kind": "adjustment_up"},
    ):
        res = client.post(
            "/transactions/import", headers=_h(token), json={"rows": [bad], "account_id": None}
        )
        assert res.status_code == 422, f"{bad} was accepted"


def test_an_oversized_file_is_refused_rather_than_run(client: TestClient) -> None:
    """A guard, not a business rule — one dropped file must not become thousands of
    inserts on an instance that sleeps."""
    token = create_account(client, "big@example.com")
    rows = [_row(on="2026-06-01") for _ in range(IMPORT_MAX_ROWS + 1)]
    res = client.post(
        "/transactions/import", headers=_h(token), json={"rows": rows, "account_id": None}
    )
    assert res.status_code == 422, res.text

    empty = client.post(
        "/transactions/import", headers=_h(token), json={"rows": [], "account_id": None}
    )
    assert empty.status_code == 422, empty.text


def test_importing_without_an_account_is_allowed_and_pre_ledger(
    client: TestClient, db: Session
) -> None:
    """Same rule as any other entry: no account means it counts as spending and not
    toward any balance."""
    token = create_account(client, "noacct@example.com")
    result = _post(client, token, None, [_row()])
    assert result["imported"] == 1

    rows = _rows(db, _user(db, "noacct@example.com"))
    assert rows[0].account_id is None


def test_imported_rows_feed_the_label_memory(client: TestClient) -> None:
    """An import is the largest source of "where does this go" evidence there is."""
    token = create_account(client, "learn-imp@example.com")
    account = _account(client, token)
    groceries = next(
        c for c in client.get("/categories", headers=_h(token)).json() if c["name"] == "Groceries"
    )
    _post(
        client,
        token,
        account,
        [_row(description="Tesco", category_id=groceries["id"])],
    )
    labels = {r["label"]: r for r in client.get("/transactions/labels", headers=_h(token)).json()}
    assert labels["tesco"]["category_id"] == groceries["id"]


def test_an_unknown_id_is_rejected_before_anything_is_written(
    client: TestClient, db: Session
) -> None:
    """Ownership is checked for every row up front, so a bad one cannot leave a
    half-finished import behind."""
    token = create_account(client, "partial@example.com")
    account = _account(client, token)
    res = client.post(
        "/transactions/import",
        headers=_h(token),
        json={
            "rows": [
                _row(description="Fine"),
                _row(description="Bad", category_id=str(uuid.uuid4())),
            ],
            "account_id": account,
        },
    )
    assert res.status_code == 422, res.text
    assert _rows(db, _user(db, "partial@example.com")) == []


def test_dates_are_taken_from_the_statement_not_today(client: TestClient, db: Session) -> None:
    """A statement is history. Stamping it with today would misdate every figure."""
    token = create_account(client, "dates@example.com")
    account = _account(client, token)
    _post(client, token, account, [_row(on="2026-06-17")])
    assert _rows(db, _user(db, "dates@example.com"))[0].occurred_on == dt.date(2026, 6, 17)

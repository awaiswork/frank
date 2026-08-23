"""Taking your data out, and taking your account off.

Two ends of one idea: this app holds somebody's whole financial history, and holding it
is only defensible if leaving is as easy as arriving. The only export before this was a
month of transactions as a CSV — a report, not your data — and there was no way at all to
delete an account.

The export has two failure modes pulling against each other, and both are covered here.
Shipping a credential in a file somebody downloads is the severe one. Silently omitting
somebody's data is the quiet one, and it is the same dishonesty as the truncated CSV: it
looks complete and is not.

`test_every_column_is_either_exported_or_deliberately_excluded` is what holds both. It
reads the columns off the models rather than restating them, so a column added later
fails the suite until somebody decides which list it belongs in — the same trick
`test_balance_signs_cover_every_kind` uses against the CHECK constraint.
"""

from __future__ import annotations

import datetime as dt
import json

from fastapi.testclient import TestClient
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.db import Base
from app.models import (
    Account,
    AuthToken,
    Category,
    RefreshSession,
    SavingsGoal,
    Transaction,
    User,
)
from app.services import export
from tests.conftest import create_account


def _h(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


def _user(db: Session, email: str) -> User | None:
    return db.scalar(select(User).where(User.email == email))


def _furnish(client: TestClient, token: str) -> None:
    """A little of everything, so the export has something of each kind to carry."""
    account = client.post(
        "/accounts",
        headers=_h(token),
        json={"name": "Current", "type": "current", "opening_balance_cents": 50_000},
    )
    assert account.status_code == 201, account.text
    category = client.get("/categories", headers=_h(token)).json()[0]
    made = client.post(
        "/transactions",
        headers=_h(token),
        json={
            "amount_cents": 4210,
            "description": "Tesco",
            "occurred_on": "2026-06-01",
            "category_id": category["id"],
            "account_id": account.json()["id"],
        },
    )
    assert made.status_code == 201, made.text
    client.put(
        f"/budgets/{category['id']}?month=2026-06",
        headers=_h(token),
        json={"limit_cents": 40_000},
    )
    goal = client.post("/goals", headers=_h(token), json={"name": "Trip", "target_cents": 100_000})
    assert goal.status_code == 201, goal.text
    client.post(
        "/recurring",
        headers=_h(token),
        json={"name": "Rent", "amount_cents": 95_000, "cadence": "monthly"},
    )
    client.post("/assets", headers=_h(token), json={"name": "Car", "group": "physical"})


# --- the export --------------------------------------------------------------


def test_the_export_carries_every_kind_of_thing_on_file(client: TestClient) -> None:
    """A month of transactions is a report. This has to be able to rebuild a ledger."""
    token = create_account(client, "export@example.com")
    _furnish(client, token)

    res = client.get("/export", headers=_h(token))
    assert res.status_code == 200, res.text
    document = res.json()

    assert document["format"] == "frankly-export"
    assert document["format_version"] == export.FORMAT_VERSION
    assert document["user"]["email"] == "export@example.com"
    for table in ("accounts", "transactions", "budgets", "savings_goals", "recurring_templates"):
        assert document[table], f"{table} is empty"
    # Every declared table is present even when it holds nothing, so a reader can tell
    # "you have no assets" from "assets were not exported".
    for table in export.TABLES:
        assert table in document, f"{table} missing from the document"


def test_it_arrives_as_a_file_rather_than_a_page(client: TestClient) -> None:
    """Forty thousand lines of JSON rendered in a tab is not somebody's data."""
    token = create_account(client, "download@example.com")
    res = client.get("/export", headers=_h(token))
    assert "attachment" in res.headers["content-disposition"]
    assert res.headers["content-disposition"].endswith('.json"')


def test_no_credential_is_ever_in_the_file(client: TestClient, db: Session) -> None:
    """The severe failure: a hash or a token loose in somebody's Downloads folder.

    Searched as raw text rather than by inspecting keys, because that catches it wherever
    it ends up — including nested inside a context snapshot.
    """
    token = create_account(client, "secrets@example.com")
    user = _user(db, "secrets@example.com")
    assert user is not None
    _furnish(client, token)

    raw = client.get("/export", headers=_h(token)).text
    assert user.password_hash not in raw
    assert "password" not in raw.lower()

    for session in db.scalars(select(RefreshSession).where(RefreshSession.user_id == user.id)):
        assert session.token_hash not in raw
    for code in db.scalars(select(AuthToken).where(AuthToken.user_id == user.id)):
        assert code.secret_hash not in raw


def test_every_column_is_either_exported_or_deliberately_excluded() -> None:
    """The guard that keeps both failures out at once.

    Read off the models rather than restated here: restating it would only prove the copy
    matches the copy. A column added later belongs to neither list and fails this, which
    forces the decision instead of defaulting to "silently missing" or "silently shipped".
    """
    checks = [("users", export.USER_COLUMNS)] + [
        (name, columns) for name, (_model, columns) in export.TABLES.items()
    ]
    for name, exported in checks:
        mapper = next(
            m for m in Base.registry.mappers if getattr(m.local_table, "name", None) == name
        )
        actual = {column.key for column in mapper.columns}
        accounted = set(exported) | set(export.EXCLUDED.get(name, ()))
        assert actual <= accounted, (
            f"{name}: {sorted(actual - accounted)} is neither exported nor excluded — "
            "add it to TABLES if it is the user's data, or to EXCLUDED with a reason"
        )
        # And nothing is named that does not exist, which would be a silent no-op.
        assert accounted <= actual, f"{name}: {sorted(accounted - actual)} is not a column"


def test_an_exact_rate_is_not_rounded_on_the_way_out(client: TestClient, db: Session) -> None:
    """`fx_rate` is exact in the database, and a float would round it.

    This file is the copy somebody keeps. Losing precision here is the one thing it must
    not do to a number.
    """
    token = create_account(client, "rate@example.com")
    _furnish(client, token)
    document = client.get("/export", headers=_h(token)).json()
    for row in document["transactions"]:
        assert isinstance(row["fx_rate"], str), "fx_rate must not become a float"


def test_one_users_export_holds_nobody_else(client: TestClient) -> None:
    alice = create_account(client, "alice-exp@example.com")
    bob = create_account(client, "bob-exp@example.com")
    _furnish(client, alice)

    document = client.get("/export", headers=_h(bob)).json()
    assert document["user"]["email"] == "bob-exp@example.com"
    assert document["transactions"] == []
    assert document["accounts"] == []


def test_the_export_needs_a_session(client: TestClient) -> None:
    assert client.get("/export").status_code == 401


# --- deleting the account ----------------------------------------------------


def test_deleting_takes_everything_with_it(client: TestClient, db: Session) -> None:
    """Including the rows that a RESTRICT could have blocked.

    `transactions.account_id` is ON DELETE RESTRICT, so the cascade from `users` reaches
    accounts and transactions by two paths. Postgres resolves the ordering itself — this
    pins that it does, so a change to the foreign-key graph fails here rather than in
    production on somebody's last action.
    """
    token = create_account(client, "gone@example.com")
    _furnish(client, token)
    user = _user(db, "gone@example.com")
    assert user is not None
    user_id = user.id

    res = client.request("DELETE", "/me", headers=_h(token), json={"email": "gone@example.com"})
    assert res.status_code == 204, res.text
    db.expire_all()

    assert _user(db, "gone@example.com") is None
    for model in (Transaction, Account, Category, SavingsGoal, RefreshSession, AuthToken):
        left = db.scalar(select(func.count()).select_from(model).where(model.user_id == user_id))
        assert left == 0, f"{model.__tablename__} still holds {left} rows"


def test_the_wrong_address_deletes_nothing(client: TestClient, db: Session) -> None:
    """The confirmation is what makes it deliberate, so it has to actually hold."""
    token = create_account(client, "typo@example.com")
    _furnish(client, token)

    for wrong in ("", "someone@else.com", "typo@example.co"):
        res = client.request("DELETE", "/me", headers=_h(token), json={"email": wrong})
        assert res.status_code in (400, 422), f"{wrong!r} was accepted"
    assert _user(db, "typo@example.com") is not None


def test_the_address_is_matched_case_insensitively(client: TestClient, db: Session) -> None:
    """Email is CITEXT here, so a capital letter is the same address — refusing it would
    be pedantry standing between somebody and their own account."""
    token = create_account(client, "caps@example.com")
    res = client.request("DELETE", "/me", headers=_h(token), json={"email": "  Caps@Example.COM  "})
    assert res.status_code == 204, res.text
    assert _user(db, "caps@example.com") is None


def test_deleting_ends_the_session_it_was_asked_from(client: TestClient) -> None:
    """A live cookie for a user who no longer exists is sent on every later request."""
    token = create_account(client, "session@example.com")
    res = client.request("DELETE", "/me", headers=_h(token), json={"email": "session@example.com"})
    assert res.status_code == 204
    assert "set-cookie" in {k.lower() for k in res.headers}
    # And the token no longer opens anything.
    assert client.get("/me", headers=_h(token)).status_code == 401


def test_deleting_needs_a_session(client: TestClient) -> None:
    assert client.request("DELETE", "/me", json={"email": "x@example.com"}).status_code == 401


def test_one_user_cannot_delete_another(client: TestClient, db: Session) -> None:
    """The confirmation names an address, and the only account it can name is your own."""
    create_account(client, "victim@example.com")
    attacker = create_account(client, "attacker@example.com")

    res = client.request(
        "DELETE", "/me", headers=_h(attacker), json={"email": "victim@example.com"}
    )
    assert res.status_code == 400, res.text
    assert _user(db, "victim@example.com") is not None
    assert _user(db, "attacker@example.com") is not None


def test_the_exported_document_is_valid_json_throughout(client: TestClient) -> None:
    """Guards the serialiser: a date, a UUID or a Decimal left raw raises at dump time."""
    token = create_account(client, "json@example.com")
    _furnish(client, token)
    raw = client.get("/export", headers=_h(token)).text
    document = json.loads(raw)
    assert isinstance(document["exported_at"], str)
    assert dt.datetime.fromisoformat(document["exported_at"])

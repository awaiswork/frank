"""Remembering which category a label goes in, without a model or a rules table.

Every log was a fresh decision: type "Coffee", then pick Eating out, every time, forever.
The information to stop asking was already in the ledger — it just had to be read back.

Two properties make this safe to trust:

**It is derived, never stored.** A rules table would be a second copy of a fact the
transactions already hold, and the two diverge the moment somebody recategorises a row.
Here, recategorising *is* the correction.

**It learns from an allow-list of kinds.** A reconciliation is the ledger admitting it
drifted, not evidence about where money goes, so `adjustment_up`/`adjustment_down` teach
nothing. Same discipline as every other direction filter in this codebase — an
unconsidered kind stays outside by default.
"""

from __future__ import annotations

import datetime as dt
import uuid

from fastapi.testclient import TestClient
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import Category, User
from app.routers.transactions import LEARNS_FROM
from tests.conftest import create_account, transaction

JUNE = dt.date(2026, 6, 1)


def _h(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


def _user(db: Session, email: str) -> User:
    user = db.scalar(select(User).where(User.email == email))
    assert user is not None
    return user


def _cat(db: Session, user: User, name: str) -> Category:
    category = db.scalar(select(Category).where(Category.user_id == user.id, Category.name == name))
    assert category is not None, name
    return category


def _log(
    db: Session,
    user: User,
    *,
    description: str,
    category: Category | None,
    on: dt.date = JUNE,
    kind: str = "expense",
    merchant: str | None = None,
) -> None:
    db.add(
        transaction(
            user_id=user.id,
            kind=kind,
            amount_cents=1200,
            description=description,
            merchant=merchant,
            occurred_on=on,
            category_id=category.id if category else None,
            source="manual",
        )
    )
    db.flush()


def _map(client: TestClient, token: str) -> dict[str, dict[str, object]]:
    return {
        row["label"]: row for row in client.get("/transactions/labels", headers=_h(token)).json()
    }


def test_a_label_remembers_where_it_was_filed(client: TestClient, db: Session) -> None:
    token = create_account(client, "learn@example.com")
    user = _user(db, "learn@example.com")
    dining = _cat(db, user, "Eating out")
    _log(db, user, description="Coffee", category=dining)

    suggestions = _map(client, token)
    assert suggestions["coffee"]["category_id"] == str(dining.id)
    assert suggestions["coffee"]["uses"] == 1


def test_matching_is_case_and_space_insensitive(client: TestClient, db: Session) -> None:
    """The client matches on this key, so it has to be the same key every time."""
    token = create_account(client, "case@example.com")
    user = _user(db, "case@example.com")
    dining = _cat(db, user, "Eating out")
    for written in ("Coffee", "coffee", "  COFFEE  "):
        _log(db, user, description=written, category=dining)

    suggestions = _map(client, token)
    assert list(suggestions) == ["coffee"], "one label, however it was typed"
    assert suggestions["coffee"]["uses"] == 3


def test_the_usual_category_wins_over_a_single_mis_tap(client: TestClient, db: Session) -> None:
    """Frequency first. One wrong tap must not retrain the suggestion."""
    token = create_account(client, "freq@example.com")
    user = _user(db, "freq@example.com")
    dining = _cat(db, user, "Eating out")
    groceries = _cat(db, user, "Groceries")
    for day in (1, 2, 3):
        _log(db, user, description="Coffee", category=dining, on=dt.date(2026, 6, day))
    # The mistake is the most recent entry, and still must not win.
    _log(db, user, description="Coffee", category=groceries, on=dt.date(2026, 6, 20))

    assert _map(client, token)["coffee"]["category_id"] == str(dining.id)


def test_a_settled_change_of_mind_eventually_wins(client: TestClient, db: Session) -> None:
    """Recency is the tie-break, so a genuine change of habit does take over."""
    token = create_account(client, "mind@example.com")
    user = _user(db, "mind@example.com")
    dining = _cat(db, user, "Eating out")
    groceries = _cat(db, user, "Groceries")
    _log(db, user, description="Coffee", category=dining, on=dt.date(2026, 6, 1))
    _log(db, user, description="Coffee", category=groceries, on=dt.date(2026, 6, 20))

    # One each: the later one is the answer.
    assert _map(client, token)["coffee"]["category_id"] == str(groceries.id)


def test_recategorising_a_transaction_moves_the_suggestion(client: TestClient, db: Session) -> None:
    """The point of deriving it. A rules table would still be pointing at the old one."""
    token = create_account(client, "recat@example.com")
    user = _user(db, "recat@example.com")
    dining = _cat(db, user, "Eating out")
    groceries = _cat(db, user, "Groceries")
    made = client.post(
        "/transactions",
        headers=_h(token),
        json={
            "amount_cents": 1200,
            "description": "Coffee",
            "occurred_on": "2026-06-01",
            "category_id": str(dining.id),
        },
    )
    assert made.status_code == 201, made.text
    assert _map(client, token)["coffee"]["category_id"] == str(dining.id)

    moved = client.patch(
        f"/transactions/{made.json()['id']}",
        headers=_h(token),
        json={"category_id": str(groceries.id)},
    )
    assert moved.status_code == 200, moved.text
    assert _map(client, token)["coffee"]["category_id"] == str(groceries.id)


def test_a_reconciliation_teaches_nothing(client: TestClient, db: Session) -> None:
    """A correction is the ledger admitting it drifted, not evidence about spending.

    The kinds are an allow-list rather than a "not an adjustment" filter, so a kind added
    later stays outside this until somebody decides otherwise.
    """
    token = create_account(client, "adjust@example.com")
    user = _user(db, "adjust@example.com")
    groceries = _cat(db, user, "Groceries")
    _log(db, user, description="Balance fix", category=groceries, kind="adjustment_up")
    _log(db, user, description="Other fix", category=groceries, kind="adjustment_down")

    assert _map(client, token) == {}
    assert "adjustment_up" not in LEARNS_FROM and "adjustment_down" not in LEARNS_FROM


def test_an_uncategorised_label_is_not_a_suggestion(client: TestClient, db: Session) -> None:
    """Nothing to suggest, and "no category" is not an answer worth pre-filling."""
    token = create_account(client, "nocat@example.com")
    user = _user(db, "nocat@example.com")
    _log(db, user, description="Mystery", category=None)
    assert _map(client, token) == {}


def test_a_parsed_merchant_is_preferred_over_the_description(
    client: TestClient, db: Session
) -> None:
    """Where a row has both, the merchant is the more stable key."""
    token = create_account(client, "merch@example.com")
    user = _user(db, "merch@example.com")
    dining = _cat(db, user, "Eating out")
    _log(db, user, description="Flat white and a bun", category=dining, merchant="Rosetta")

    suggestions = _map(client, token)
    assert "rosetta" in suggestions
    assert "flat white and a bun" not in suggestions


def test_one_users_habits_are_not_offered_to_another(client: TestClient, db: Session) -> None:
    alice = create_account(client, "alice-label@example.com")
    bob = create_account(client, "bob-label@example.com")
    user = _user(db, "alice-label@example.com")
    _log(db, user, description="Coffee", category=_cat(db, user, "Eating out"))

    assert "coffee" in _map(client, alice)
    assert _map(client, bob) == {}


def test_a_deleted_category_stops_being_suggested(client: TestClient, db: Session) -> None:
    """The rows survive a category deletion and become uncategorised, so this must too.

    A stored rule would now point at a category that no longer exists.
    """
    token = create_account(client, "delcat@example.com")
    user = _user(db, "delcat@example.com")
    gym = Category(user_id=user.id, name=f"Gym {uuid.uuid4().hex[:6]}", kind="expense")
    db.add(gym)
    db.flush()
    _log(db, user, description="Monthly pass", category=gym)
    assert "monthly pass" in _map(client, token)

    assert client.delete(f"/categories/{gym.id}", headers=_h(token)).status_code == 204
    assert _map(client, token) == {}

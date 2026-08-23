"""Categories the user owns, rather than the seven they were handed.

The seed list was the whole list, and budgets are keyed on a category — so a spending
category nobody thought of at registration was one you could never budget for. These
cover the four routes that fixed that, and the three rules that shape them.

The rules, and the failure each prevents:

* **`kind` is fixed once anything is filed under it.** Nothing on a transaction records
  which kind its category had when it was written, so flipping it under a month of
  groceries leaves them under an income heading with no way to tell how they got there.
* **Deleting is not a no-op, so it says what it will do.** `GET` carries the counts.
* **Merging moves history rather than orphaning it** — including budgets, where the
  unique constraint on `(user_id, category_id, month)` means two limits meeting in one
  month have to be resolved rather than both moved.
"""

from __future__ import annotations

import datetime as dt

from fastapi.testclient import TestClient
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import Budget, Category, Transaction, User
from tests.conftest import create_account, transaction

JUNE = dt.date(2026, 6, 1)


def _h(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


def _user(db: Session, email: str) -> User:
    user = db.scalar(select(User).where(User.email == email))
    assert user is not None
    return user


def _by_name(client: TestClient, token: str, name: str) -> dict[str, object]:
    for row in client.get("/categories", headers=_h(token)).json():
        if row["name"] == name:
            return dict(row)
    raise AssertionError(f"no category named {name!r}")


# --- creating ----------------------------------------------------------------


def test_a_user_can_add_a_category_the_seed_never_offered(client: TestClient) -> None:
    """The wall this removes: no Childcare category meant no Childcare budget."""
    token = create_account(client, "new@example.com")
    made = client.post(
        "/categories",
        headers=_h(token),
        json={"name": "Childcare", "kind": "expense", "color": "#62B0CE"},
    )
    assert made.status_code == 201, made.text
    assert made.json()["name"] == "Childcare"
    assert made.json()["transaction_count"] == 0

    # And it is immediately usable as a budget key, which was the point.
    budget = client.put(
        f"/budgets/{made.json()['id']}?month=2026-06",
        headers=_h(token),
        json={"limit_cents": 40_000},
    )
    assert budget.status_code == 200, budget.text


def test_names_are_unique_per_user_whatever_the_casing(client: TestClient) -> None:
    """The index is on `lower(name)`, and the route reports the constraint's answer.

    Checked by catching the IntegrityError rather than by SELECTing first: a read then a
    write is two statements that can disagree, and the index is what is actually true.
    """
    token = create_account(client, "dupe@example.com")
    assert client.post("/categories", headers=_h(token), json={"name": "Gym"}).status_code == 201
    clash = client.post("/categories", headers=_h(token), json={"name": "gYm"})
    assert clash.status_code == 409, clash.text


def test_one_users_name_does_not_block_anothers(client: TestClient) -> None:
    a = create_account(client, "a-names@example.com")
    b = create_account(client, "b-names@example.com")
    assert client.post("/categories", headers=_h(a), json={"name": "Gym"}).status_code == 201
    assert client.post("/categories", headers=_h(b), json={"name": "Gym"}).status_code == 201


def test_a_colour_has_to_be_a_colour(client: TestClient) -> None:
    """It is interpolated into a `style` attribute, and an unparseable one renders as
    the fallback grey — which reads as a category that failed, not one with no colour."""
    token = create_account(client, "color@example.com")
    for bad in ("red", "#GGGGGG", "#FFF", "javascript:alert(1)"):
        res = client.post("/categories", headers=_h(token), json={"name": bad, "color": bad})
        assert res.status_code == 422, f"{bad!r} was accepted"


def test_a_name_is_trimmed_rather_than_stored_with_its_spaces(client: TestClient) -> None:
    token = create_account(client, "trim@example.com")
    made = client.post("/categories", headers=_h(token), json={"name": "  Gym  "})
    assert made.json()["name"] == "Gym"


# --- editing -----------------------------------------------------------------


def test_renaming_and_recolouring_work_at_any_time(client: TestClient, db: Session) -> None:
    """Nothing keys off the name, so a rename is safe however much is filed under it."""
    token = create_account(client, "rename@example.com")
    user = _user(db, "rename@example.com")
    groceries = _by_name(client, token, "Groceries")
    db.add(
        transaction(
            user_id=user.id,
            kind="expense",
            amount_cents=1200,
            description="Shop",
            occurred_on=JUNE,
            category_id=groceries["id"],
            source="manual",
        )
    )
    db.flush()

    res = client.patch(
        f"/categories/{groceries['id']}",
        headers=_h(token),
        json={"name": "Food shop", "color": "#DB85C6"},
    )
    assert res.status_code == 200, res.text
    assert res.json()["name"] == "Food shop"
    assert res.json()["color"] == "#DB85C6"
    assert res.json()["transaction_count"] == 1


def test_a_colour_can_be_cleared_but_only_by_saying_so(client: TestClient) -> None:
    """Explicit null clears; an omitted key keeps. Same distinction `PATCH /me` draws."""
    token = create_account(client, "clear@example.com")
    made = client.post(
        "/categories", headers=_h(token), json={"name": "Gym", "color": "#62B0CE"}
    ).json()

    kept = client.patch(f"/categories/{made['id']}", headers=_h(token), json={"name": "Gym club"})
    assert kept.json()["color"] == "#62B0CE"

    cleared = client.patch(f"/categories/{made['id']}", headers=_h(token), json={"color": None})
    assert cleared.json()["color"] is None


def test_kind_can_be_corrected_while_the_category_is_empty(client: TestClient) -> None:
    token = create_account(client, "kind-ok@example.com")
    made = client.post(
        "/categories", headers=_h(token), json={"name": "Freelance", "kind": "expense"}
    ).json()
    fixed = client.patch(f"/categories/{made['id']}", headers=_h(token), json={"kind": "income"})
    assert fixed.status_code == 200, fixed.text
    assert fixed.json()["kind"] == "income"


def test_kind_is_fixed_once_something_is_filed_under_it(client: TestClient, db: Session) -> None:
    """The rule, and the reason: the transactions cannot be re-examined afterwards.

    A transaction carries its own `kind`, so flipping the category's does not move any
    money — it just files a month of groceries under an income heading, correct in the
    ledger and nonsense on screen.
    """
    token = create_account(client, "kind-no@example.com")
    user = _user(db, "kind-no@example.com")
    groceries = _by_name(client, token, "Groceries")
    db.add(
        transaction(
            user_id=user.id,
            kind="expense",
            amount_cents=1200,
            description="Shop",
            occurred_on=JUNE,
            category_id=groceries["id"],
            source="manual",
        )
    )
    db.flush()

    refused = client.patch(
        f"/categories/{groceries['id']}", headers=_h(token), json={"kind": "income"}
    )
    assert refused.status_code == 409, refused.text
    assert db.get(Category, groceries["id"]).kind == "expense"  # type: ignore[union-attr]


def test_restating_the_same_kind_is_not_a_conflict(client: TestClient, db: Session) -> None:
    """A client PATCHing the whole form back must not be told its own kind is a clash."""
    token = create_account(client, "kind-same@example.com")
    user = _user(db, "kind-same@example.com")
    groceries = _by_name(client, token, "Groceries")
    db.add(
        transaction(
            user_id=user.id,
            kind="expense",
            amount_cents=1200,
            description="Shop",
            occurred_on=JUNE,
            category_id=groceries["id"],
            source="manual",
        )
    )
    db.flush()

    res = client.patch(
        f"/categories/{groceries['id']}",
        headers=_h(token),
        json={"name": "Groceries", "kind": "expense"},
    )
    assert res.status_code == 200, res.text


# --- counts ------------------------------------------------------------------


def test_the_counts_say_what_deleting_would_cost(client: TestClient, db: Session) -> None:
    """Deleting is not a no-op, and a button labelled "Delete" cannot say so on its own."""
    token = create_account(client, "counts@example.com")
    user = _user(db, "counts@example.com")
    groceries = _by_name(client, token, "Groceries")
    for i in range(3):
        db.add(
            transaction(
                user_id=user.id,
                kind="expense",
                amount_cents=100 + i,
                description=f"Shop {i}",
                occurred_on=JUNE,
                category_id=groceries["id"],
                source="manual",
            )
        )
    db.add(Budget(user_id=user.id, category_id=groceries["id"], month=JUNE, limit_cents=40_000))
    db.flush()

    row = _by_name(client, token, "Groceries")
    assert (row["transaction_count"], row["budget_count"]) == (3, 1)

    # Independent tallies, not one join: a fan-out across three one-to-many tables would
    # report 3 budgets here rather than 1.
    untouched = _by_name(client, token, "Transport")
    assert (untouched["transaction_count"], untouched["budget_count"]) == (0, 0)


# --- deleting ----------------------------------------------------------------


def test_deleting_leaves_the_money_and_takes_the_label(client: TestClient, db: Session) -> None:
    """Transactions keep their amount and lose their category; budgets for it go.

    A limit on a category that no longer exists is not a limit on anything, so the
    cascade is right — but the spending is real and must survive.
    """
    token = create_account(client, "del@example.com")
    user = _user(db, "del@example.com")
    groceries = _by_name(client, token, "Groceries")
    db.add(
        transaction(
            user_id=user.id,
            kind="expense",
            amount_cents=1200,
            description="Shop",
            occurred_on=JUNE,
            category_id=groceries["id"],
            source="manual",
        )
    )
    db.add(Budget(user_id=user.id, category_id=groceries["id"], month=JUNE, limit_cents=40_000))
    db.flush()

    gone = client.delete(f"/categories/{groceries['id']}", headers=_h(token))
    assert gone.status_code == 204, gone.text
    db.expire_all()

    rows = db.scalars(select(Transaction).where(Transaction.user_id == user.id)).all()
    assert len(rows) == 1, "the spending must not be deleted with its label"
    assert rows[0].base_amount_cents == 1200
    assert rows[0].category_id is None
    assert db.scalars(select(Budget).where(Budget.user_id == user.id)).all() == []


def test_a_category_belonging_to_someone_else_is_simply_not_found(client: TestClient) -> None:
    alice = create_account(client, "alice-cat@example.com")
    bob = create_account(client, "bob-cat@example.com")
    hers = _by_name(client, alice, "Groceries")
    assert client.delete(f"/categories/{hers['id']}", headers=_h(bob)).status_code == 404
    assert (
        client.patch(f"/categories/{hers['id']}", headers=_h(bob), json={"name": "x"}).status_code
        == 404
    )


# --- merging -----------------------------------------------------------------


def test_merging_moves_the_history_rather_than_orphaning_it(
    client: TestClient, db: Session
) -> None:
    """Two names for one thing is how a category list normally goes wrong."""
    token = create_account(client, "merge@example.com")
    user = _user(db, "merge@example.com")
    groceries = _by_name(client, token, "Groceries")
    food = client.post("/categories", headers=_h(token), json={"name": "Food"}).json()
    db.add(
        transaction(
            user_id=user.id,
            kind="expense",
            amount_cents=1200,
            description="Shop",
            occurred_on=JUNE,
            category_id=food["id"],
            source="manual",
        )
    )
    db.flush()

    merged = client.delete(f"/categories/{food['id']}?into={groceries['id']}", headers=_h(token))
    assert merged.status_code == 204, merged.text
    db.expire_all()

    rows = db.scalars(select(Transaction).where(Transaction.user_id == user.id)).all()
    assert len(rows) == 1
    assert str(rows[0].category_id) == groceries["id"], "history was orphaned, not moved"
    assert db.get(Category, food["id"]) is None


def test_two_budgets_meeting_in_one_month_are_added_together(
    client: TestClient, db: Session
) -> None:
    """The one part the unique constraint will not let be a blanket UPDATE.

    Summed, because these are two limits on two things that are now one thing: €200 of
    Food plus €300 of Groceries is €500 of Groceries, and that is the only answer that
    leaves the month's total allowance unchanged.
    """
    token = create_account(client, "merge-budget@example.com")
    user = _user(db, "merge-budget@example.com")
    groceries = _by_name(client, token, "Groceries")
    food = client.post("/categories", headers=_h(token), json={"name": "Food"}).json()
    july = dt.date(2026, 7, 1)
    db.add_all(
        [
            Budget(user_id=user.id, category_id=groceries["id"], month=JUNE, limit_cents=300_00),
            Budget(user_id=user.id, category_id=food["id"], month=JUNE, limit_cents=200_00),
            # July only exists on the source, so it moves across untouched.
            Budget(user_id=user.id, category_id=food["id"], month=july, limit_cents=150_00),
        ]
    )
    db.flush()

    assert (
        client.delete(f"/categories/{food['id']}?into={groceries['id']}", headers=_h(token))
    ).status_code == 204
    db.expire_all()

    remaining = {
        (b.month, b.limit_cents)
        for b in db.scalars(select(Budget).where(Budget.user_id == user.id)).all()
    }
    assert remaining == {(JUNE, 500_00), (july, 150_00)}


def test_merging_across_kinds_is_refused(client: TestClient) -> None:
    """It would file spending under income, or the other way round."""
    token = create_account(client, "merge-kind@example.com")
    groceries = _by_name(client, token, "Groceries")
    income = _by_name(client, token, "Income")
    refused = client.delete(f"/categories/{groceries['id']}?into={income['id']}", headers=_h(token))
    assert refused.status_code == 422, refused.text


def test_merging_into_itself_is_refused(client: TestClient) -> None:
    token = create_account(client, "merge-self@example.com")
    groceries = _by_name(client, token, "Groceries")
    res = client.delete(f"/categories/{groceries['id']}?into={groceries['id']}", headers=_h(token))
    assert res.status_code == 422, res.text


def test_merging_into_someone_elses_category_is_not_found(client: TestClient) -> None:
    """Otherwise this is a route for moving your rows onto a stranger's category."""
    alice = create_account(client, "alice-merge@example.com")
    bob = create_account(client, "bob-merge@example.com")
    hers = _by_name(client, alice, "Groceries")
    his = _by_name(client, bob, "Groceries")
    res = client.delete(f"/categories/{his['id']}?into={hers['id']}", headers=_h(bob))
    assert res.status_code == 404, res.text

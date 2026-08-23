"""Categories — the user's own, not a fixed list handed out at registration.

Seven are seeded on signup (`app/seed.py`) as a starting point. Everything here exists
because a starting point that cannot be changed is a wall: budgets are keyed on a
category, so a spending category the seed did not think of was a category you could not
budget for, ever.

**No migration was needed for any of this.** The `categories` table already had a name, a
kind, a colour and a unique index on `(user_id, lower(name))`; the three foreign keys
pointing at it already declared what should happen when one goes away. What was missing
was the four routes.

Three rules shape what follows, and each is a decision rather than an omission:

**A category's `kind` is fixed once anything is filed under it.** It decides which picker
the category appears in, and moving it after the fact leaves expenses sitting under an
income heading with no way to tell how they got there. While nothing points at it,
changing it is free and it is simply a correction.

**Deleting says what it will do first.** `GET /categories` carries the counts, because the
deletion is not a no-op: transactions and recurring templates keep their money and lose
their category, and budgets for it are removed outright. That is the right behaviour — a
limit on a category that no longer exists is not a limit on anything — but it is not
guessable from a button labelled "Delete".

**Merging is a first-class operation, not delete-then-retype.** Two names for one thing is
the normal way a category list goes wrong, and the fix has to move the history rather than
orphan it. See `delete_category` for what happens to two budgets that meet in one month.
"""

from __future__ import annotations

import uuid
from typing import Annotated

from fastapi import APIRouter, HTTPException, Query, status
from sqlalchemy import func, select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.deps import CurrentUser, DbSession
from app.models import Budget, Category, RecurringTemplate, Transaction
from app.schemas import CategoryCreate, CategoryOut, CategoryUpdate

router = APIRouter(prefix="/categories", tags=["categories"])

#: Ordered so the picker reads the same everywhere: expenses first, then A–Z.
_ORDER = (Category.kind.desc(), Category.name)


def _owned(db: Session, user_id: uuid.UUID, category_id: uuid.UUID) -> Category:
    category = db.get(Category, category_id)
    if category is None or category.user_id != user_id:
        # 404 rather than 403 for someone else's id: whether it exists is not this
        # user's business either way.
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Category not found")
    return category


def _counts(db: Session, user_id: uuid.UUID) -> dict[uuid.UUID, tuple[int, int, int]]:
    """Per category: transactions, budgets, recurring templates.

    Three grouped reads rather than one join. A join across three independent
    one-to-many tables multiplies their rows together, so each count comes back as a
    product of the others — the classic fan-out, wrong in a way that still looks like a
    plausible number.
    """
    transactions = {
        cid: int(n)
        for cid, n in db.execute(
            select(Transaction.category_id, func.count())
            .where(Transaction.user_id == user_id, Transaction.category_id.is_not(None))
            .group_by(Transaction.category_id)
        )
        if cid is not None
    }
    budgets = {
        cid: int(n)
        for cid, n in db.execute(
            select(Budget.category_id, func.count())
            .where(Budget.user_id == user_id)
            .group_by(Budget.category_id)
        )
    }
    recurring = {
        cid: int(n)
        for cid, n in db.execute(
            select(RecurringTemplate.category_id, func.count())
            .where(
                RecurringTemplate.user_id == user_id,
                RecurringTemplate.category_id.is_not(None),
            )
            .group_by(RecurringTemplate.category_id)
        )
        if cid is not None
    }
    keys = transactions.keys() | budgets.keys() | recurring.keys()
    return {
        key: (transactions.get(key, 0), budgets.get(key, 0), recurring.get(key, 0)) for key in keys
    }


def _out(category: Category, counts: tuple[int, int, int]) -> CategoryOut:
    transactions, budgets, recurring = counts
    return CategoryOut(
        id=category.id,
        name=category.name,
        kind=category.kind,  # type: ignore[arg-type]
        color=category.color,
        transaction_count=transactions,
        budget_count=budgets,
        recurring_count=recurring,
    )


@router.get("", response_model=list[CategoryOut])
def list_categories(user: CurrentUser, db: DbSession) -> list[CategoryOut]:
    counts = _counts(db, user.id)
    categories = db.scalars(select(Category).where(Category.user_id == user.id).order_by(*_ORDER))
    return [_out(c, counts.get(c.id, (0, 0, 0))) for c in categories]


@router.post("", response_model=CategoryOut, status_code=status.HTTP_201_CREATED)
def create_category(body: CategoryCreate, user: CurrentUser, db: DbSession) -> CategoryOut:
    """Add one. Names are unique per user, case-insensitively, in the database.

    The uniqueness is caught from the constraint rather than checked first: a SELECT
    then an INSERT is two statements that can disagree, and the index is the thing that
    is actually true.
    """
    category = Category(user_id=user.id, name=body.name.strip(), kind=body.kind, color=body.color)
    db.add(category)
    try:
        db.flush()
    except IntegrityError as exc:
        db.rollback()
        raise HTTPException(
            status.HTTP_409_CONFLICT, f"You already have a category called {body.name.strip()!r}."
        ) from exc
    db.commit()
    return _out(category, (0, 0, 0))


@router.patch("/{category_id}", response_model=CategoryOut)
def update_category(
    category_id: uuid.UUID, body: CategoryUpdate, user: CurrentUser, db: DbSession
) -> CategoryOut:
    """Rename, recolour, or — while it is still empty — change what kind it is.

    Renaming is safe at any time: nothing keys off the name. `kind` is not, because it
    decides which picker the category appears in and nothing on a transaction records
    which kind its category had when it was filed. Flipping it under a month of
    groceries leaves them under an income heading, correct in the ledger and nonsense on
    screen, with no way to tell how they got there.
    """
    category = _owned(db, user.id, category_id)
    fields = body.model_dump(exclude_unset=True)

    if "kind" in fields and fields["kind"] is not None and fields["kind"] != category.kind:
        counts = _counts(db, user.id).get(category_id, (0, 0, 0))
        if any(counts):
            raise HTTPException(
                status.HTTP_409_CONFLICT,
                "There's already spending filed under this category, so it can't change "
                "between expense and income. Make a new one instead.",
            )
        category.kind = fields["kind"]

    if "name" in fields and fields["name"] is not None:
        category.name = str(fields["name"]).strip()
    # An explicit null clears the colour; leaving the key out keeps it. Same distinction
    # `PATCH /me` draws for timezone, for the same reason.
    if "color" in fields:
        category.color = fields["color"]

    try:
        db.flush()
    except IntegrityError as exc:
        db.rollback()
        raise HTTPException(
            status.HTTP_409_CONFLICT, "You already have a category with that name."
        ) from exc
    db.commit()
    return _out(category, _counts(db, user.id).get(category_id, (0, 0, 0)))


@router.delete("/{category_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_category(
    category_id: uuid.UUID,
    user: CurrentUser,
    db: DbSession,
    into: Annotated[uuid.UUID | None, Query()] = None,
) -> None:
    """Remove it — on its own, or by merging it into another.

    **Plain delete** leans on the foreign keys already declared on the table: transactions
    and recurring templates keep their money and lose their category, budgets for it go.
    A limit on a category that no longer exists is not a limit on anything.

    **`?into=` merges**, which is what people actually want when a list has grown two
    names for one thing. Transactions and templates are reassigned before the row goes,
    so no history is orphaned.

    Budgets are the awkward part: `(user_id, category_id, month)` is unique, so two
    budgets meeting in the same month cannot both be reassigned. They are **summed**.
    Two limits describing two things that are now one thing add up — €200 of Food plus
    €300 of Groceries is €500 of Groceries, and that is the only answer that leaves the
    month's total allowance unchanged. (Contrast `aggregates._reserved`, which takes a
    max: there the budget and the forecast are two descriptions of the *same*
    commitment, so adding them would reserve it twice.)
    """
    category = _owned(db, user.id, category_id)

    if into is not None:
        if into == category_id:
            raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "That's the same category.")
        target = _owned(db, user.id, into)
        if target.kind != category.kind:
            raise HTTPException(
                status.HTTP_422_UNPROCESSABLE_CONTENT,
                "Those two aren't the same kind, so merging them would file spending "
                "under income or the other way round.",
            )
        _merge_budgets(db, user.id, category_id, into)
        for model in (Transaction, RecurringTemplate):
            db.execute(
                update(model)
                .where(model.user_id == user.id, model.category_id == category_id)
                .values(category_id=into)
            )

    db.delete(category)
    db.commit()


def _merge_budgets(db: Session, user_id: uuid.UUID, source: uuid.UUID, target: uuid.UUID) -> None:
    """Move the source's budgets onto the target, adding where both hold a month.

    Done before the reassignment above and as its own function because the unique
    constraint makes it the one part that cannot be a blanket UPDATE. Rows that would
    collide are folded into the row already there and deleted; the rest are moved.
    """
    existing = {
        month: row
        for month, row in db.execute(
            select(Budget.month, Budget).where(
                Budget.user_id == user_id, Budget.category_id == target
            )
        )
    }
    moving = db.scalars(
        select(Budget).where(Budget.user_id == user_id, Budget.category_id == source)
    ).all()
    for budget in moving:
        clash = existing.get(budget.month)
        if clash is None:
            budget.category_id = target
        else:
            clash.limit_cents += budget.limit_cents
            db.delete(budget)
    db.flush()

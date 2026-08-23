"""Transactions CRUD — every query scoped by the authenticated user (§8, §10)."""

from __future__ import annotations

import datetime as dt
import uuid
from typing import Annotated

from fastapi import APIRouter, HTTPException, Query, status
from sqlalchemy import func, select
from sqlalchemy.orm import Session
from sqlalchemy.sql.elements import ColumnElement

from app.deps import CurrentUser, DbSession, LedgerUpToDate, Today
from app.models import Account, Category, Transaction
from app.schemas import (
    LabelSuggestion,
    TransactionCreate,
    TransactionOut,
    TransactionsPage,
    TransactionUpdate,
)
from app.services.aggregates import month_bounds, parse_month
from app.services.money import NoRate, in_base

router = APIRouter(prefix="/transactions", tags=["transactions"])

PAGE_SIZE = 50


def _owned_transaction(db: Session, user_id: uuid.UUID, tx_id: uuid.UUID) -> Transaction:
    tx = db.get(Transaction, tx_id)
    if tx is None or tx.user_id != user_id:
        # 404 (not 403) so we never reveal another user's rows exist.
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Transaction not found")
    return tx


def _require_owned_category(db: Session, user_id: uuid.UUID, category_id: uuid.UUID | None) -> None:
    if category_id is None:
        return
    cat = db.get(Category, category_id)
    if cat is None or cat.user_id != user_id:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "Unknown category")


def _require_owned_account(db: Session, user_id: uuid.UUID, account_id: uuid.UUID | None) -> None:
    """NULL is allowed and means unassigned — see migration 0007.

    An archived account is refused: it is still owed its history, but nothing new
    should land in a balance the user has put away.
    """
    if account_id is None:
        return
    account = db.get(Account, account_id)
    if account is None or account.user_id != user_id:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "Unknown account")
    if account.archived_at is not None:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "That account is archived")


def _require_transfer_shape(
    kind: str,
    account_id: uuid.UUID | None,
    counter_account_id: uuid.UUID | None,
    category_id: uuid.UUID | None,
) -> None:
    """The same rules as ck_transactions_transfer_shape, said in words.

    The constraint is what makes a malformed transfer impossible; this exists so the
    user gets a sentence instead of a 500 from a violated CHECK. Deliberately a
    restatement rather than the only guard — a check that lives solely in a router is
    a check the next writer can route around.
    """
    if kind == "transfer":
        if account_id is None or counter_account_id is None:
            raise HTTPException(
                status.HTTP_422_UNPROCESSABLE_CONTENT,
                "A transfer needs an account at both ends.",
            )
        if account_id == counter_account_id:
            raise HTTPException(
                status.HTTP_422_UNPROCESSABLE_CONTENT,
                "A transfer needs two different accounts.",
            )
        if category_id is not None:
            # Categories are how spend reaches budgets, and moving your own money is
            # not spending. Refusing here keeps that true by construction.
            raise HTTPException(
                status.HTTP_422_UNPROCESSABLE_CONTENT,
                "A transfer between your own accounts isn't spending, so it has no category.",
            )
    elif counter_account_id is not None:
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_CONTENT,
            "Only a transfer has a second account.",
        )


def _filters(
    user: CurrentUser,
    today: dt.date,
    month: str | None,
    category_id: uuid.UUID | None,
    q: str | None,
) -> list[ColumnElement[bool]]:
    """The WHERE clauses, built once so the page and its count cannot disagree.

    They were inline in the query and there was only one query. A `total` counted with
    even slightly different filters would be worse than no total at all — it would put a
    precise wrong number under a list that looked right.
    """
    where: list[ColumnElement[bool]] = [Transaction.user_id == user.id]
    if month is not None:
        start, end = month_bounds(parse_month(month, today=today))
        where += [Transaction.occurred_on >= start, Transaction.occurred_on < end]
    if category_id is not None:
        where.append(Transaction.category_id == category_id)
    if q:
        like = f"%{q}%"
        where.append(Transaction.description.ilike(like) | Transaction.merchant.ilike(like))
    return where


#: Which kinds teach the category memory below. An allow-list, like every other
#: direction filter in this codebase: `adjustment_up` and `adjustment_down` are the
#: ledger admitting it drifted, and a reconciliation should not teach anything about
#: where money goes. A transfer cannot carry a category at all — the CHECK forbids it —
#: but naming the three that do keeps a fourth kind outside this by default.
LEARNS_FROM = ("expense", "income", "refund")

#: How many labels to hand back. The client holds the whole map and matches locally, so
#: this is the only thing bounding that payload. Well past what a person types in a year.
LABEL_LIMIT = 300


@router.get("/labels", response_model=list[LabelSuggestion])
def label_suggestions(user: CurrentUser, db: DbSession) -> list[LabelSuggestion]:
    """What this user has filed under which category, by the label they typed.

    Auto-categorisation without a model and without a rules table. `QuickAdd` has no
    merchant field — it records one free-text description — so the label is that, or the
    parsed merchant where a row has one.

    **Derived, not stored**, for the same reason balances and net worth are: a stored
    rule is a second copy of a fact the ledger already holds, and the two drift the first
    time someone recategorises a transaction. This cannot drift, and it needed no
    migration.

    Ties go to the category used **most often**, then to the most recent. Frequency
    first because a single mis-tap should not retrain the suggestion; recency second
    because changing your mind should eventually win.

    Route order matters: this must stay above any `/{tx_id}` GET, or "labels" would be
    read as a transaction id. There is no such route today, which is why it is only a
    comment.
    """
    label = func.lower(func.trim(func.coalesce(Transaction.merchant, Transaction.description)))
    rows = db.execute(
        select(
            label.label("label"),
            Transaction.category_id,
            func.count().label("uses"),
            func.max(Transaction.occurred_on).label("last_on"),
        )
        .where(
            Transaction.user_id == user.id,
            Transaction.category_id.is_not(None),
            Transaction.kind.in_(LEARNS_FROM),
            label != "",
        )
        .group_by(label, Transaction.category_id)
    ).all()

    # One row per label: most-used wins, then most recent.
    best: dict[str, tuple[int, dt.date, uuid.UUID]] = {}
    for text_label, category_id, uses, last_on in rows:
        if category_id is None:  # pragma: no cover — excluded in the WHERE above
            continue
        candidate = (int(uses), last_on, category_id)
        current = best.get(text_label)
        if current is None or candidate[:2] > current[:2]:
            best[text_label] = candidate

    ranked = sorted(best.items(), key=lambda kv: (kv[1][1], kv[1][0]), reverse=True)
    return [
        LabelSuggestion(label=text_label, category_id=category_id, uses=uses)
        for text_label, (uses, _last_on, category_id) in ranked[:LABEL_LIMIT]
    ]


@router.get("", response_model=TransactionsPage, dependencies=[LedgerUpToDate])
def list_transactions(
    user: CurrentUser,
    db: DbSession,
    today: Today,
    month: Annotated[str | None, Query(pattern=r"^\d{4}-\d{2}$")] = None,
    category_id: uuid.UUID | None = None,
    q: Annotated[str | None, Query(max_length=200)] = None,
    page: Annotated[int, Query(ge=1)] = 1,
) -> TransactionsPage:
    """One page, plus how much there is. See `TransactionsPage` for why the count."""
    where = _filters(user, today, month, category_id, q)
    total = int(db.scalar(select(func.count()).select_from(Transaction).where(*where)) or 0)
    offset = (page - 1) * PAGE_SIZE
    items = list(
        db.scalars(
            select(Transaction)
            .where(*where)
            .order_by(Transaction.occurred_on.desc(), Transaction.created_at.desc())
            .limit(PAGE_SIZE)
            .offset(offset)
        )
    )
    return TransactionsPage(
        items=[TransactionOut.model_validate(t) for t in items],
        total=total,
        page=page,
        page_size=PAGE_SIZE,
        has_more=offset + len(items) < total,
    )


@router.post("", response_model=TransactionOut, status_code=status.HTTP_201_CREATED)
def create_transaction(body: TransactionCreate, user: CurrentUser, db: DbSession) -> Transaction:
    _require_owned_category(db, user.id, body.category_id)
    _require_owned_account(db, user.id, body.account_id)
    _require_owned_account(db, user.id, body.counter_account_id)
    _require_transfer_shape(body.kind, body.account_id, body.counter_account_id, body.category_id)
    try:
        currency, base_cents, rate = in_base(
            user,
            body.amount_cents,
            currency=body.currency,
            base_amount_cents=body.base_amount_cents,
            db=db,
            on=body.occurred_on,
        )
    except NoRate as exc:
        # Asking rather than guessing. A made-up conversion would enter every total
        # that reads it looking exactly like a real one.
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_CONTENT,
            f"No {exc.args[0]} rate for {body.occurred_on}. "
            "Enter what it came to in your own currency.",
        ) from exc
    tx = Transaction(
        user_id=user.id,
        currency=currency,
        base_amount_cents=base_cents,
        fx_rate=rate,
        category_id=body.category_id,
        account_id=body.account_id,
        counter_account_id=body.counter_account_id,
        kind=body.kind,
        amount_cents=body.amount_cents,
        description=body.description,
        merchant=body.merchant,
        occurred_on=body.occurred_on,
        source="manual",
    )
    db.add(tx)
    db.commit()
    return tx


@router.patch("/{tx_id}", response_model=TransactionOut)
def update_transaction(
    tx_id: uuid.UUID, body: TransactionUpdate, user: CurrentUser, db: DbSession
) -> Transaction:
    tx = _owned_transaction(db, user.id, tx_id)
    data = body.model_dump(exclude_unset=True)
    if "category_id" in data:
        _require_owned_category(db, user.id, data["category_id"])
    if "account_id" in data:
        _require_owned_account(db, user.id, data["account_id"])
    if "counter_account_id" in data:
        _require_owned_account(db, user.id, data["counter_account_id"])
    for field, value in data.items():
        setattr(tx, field, value)
    # Validated against the row as it will be, not as it arrived: a patch that only
    # changes `kind` still has to produce a legal shape with the fields already there.
    _require_transfer_shape(tx.kind, tx.account_id, tx.counter_account_id, tx.category_id)
    db.commit()
    return tx


@router.delete("/{tx_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_transaction(tx_id: uuid.UUID, user: CurrentUser, db: DbSession) -> None:
    tx = _owned_transaction(db, user.id, tx_id)
    db.delete(tx)
    db.commit()

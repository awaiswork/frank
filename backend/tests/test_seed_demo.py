"""The demo seeder is a write path like any other, and has to keep up with the schema.

It had no test, so when `currency`, `base_amount_cents` and `fx_rate` became NOT NULL
it went on writing rows without them and failed on its first insert, unnoticed until
somebody needed a demo account.
"""

from __future__ import annotations

from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app import seed_demo
from app.models import Budget, Transaction, User


def test_seed_demo_writes_a_complete_account(db: Session) -> None:
    assert seed_demo.seed_demo(db) is True

    user = db.scalar(select(User).where(User.email == seed_demo.DEMO_EMAIL))
    assert user is not None
    assert user.email_verified_at is not None  # nobody can read the demo inbox

    rows = list(db.scalars(select(Transaction).where(Transaction.user_id == user.id)))
    assert rows, "a demo with no history shows nothing"
    for tx in rows:
        # Recorded in the reporting currency, at a rate of exactly one.
        assert tx.currency == user.currency
        assert tx.base_amount_cents == tx.amount_cents
        assert tx.fx_rate == 1

    budgets = db.scalar(select(func.count()).select_from(Budget).where(Budget.user_id == user.id))
    assert budgets


def test_seed_demo_is_idempotent(db: Session) -> None:
    assert seed_demo.seed_demo(db) is True
    assert seed_demo.seed_demo(db) is False
    count = db.scalar(
        select(func.count()).select_from(User).where(User.email == seed_demo.DEMO_EMAIL)
    )
    assert count == 1

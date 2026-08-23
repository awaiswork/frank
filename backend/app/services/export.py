"""Everything this app holds about one person, in one document.

The only export was one month of transactions as a CSV. That is a report, not your data:
it cannot rebuild a ledger, it drops accounts, budgets, goals, assets and every schedule,
and it says nothing about what else is on file.

Two rules shape what follows, and they pull against each other on purpose.

**Nothing sensitive may leave.** A password hash, a session token or an OAuth refresh
token in a downloadable file is a credential loose in somebody's Downloads folder. So
every column that ships is named here, one by one. `SELECT *` would be shorter and would
export the next secret column somebody adds without anyone noticing.

**Nothing of theirs may be silently missing.** But an allow-list has its own failure: a
column added later is quietly absent, and an export that looks complete and is not is the
same dishonesty this app refuses everywhere else. So `test_export.py` reads the columns
straight off the models and asserts each one is either exported or *deliberately* named
as excluded. Adding a column fails that test until somebody decides which it is — the
same trick `test_balance_signs_cover_every_kind` uses against the CHECK constraint.
"""

from __future__ import annotations

import datetime as dt
import decimal
import uuid
from typing import Any

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.db import Base
from app.models import (
    Account,
    AdviceRequest,
    Asset,
    AssetValuation,
    Budget,
    Category,
    DailyNote,
    GoalContribution,
    NotificationSetting,
    RecurringSkip,
    RecurringTemplate,
    SavingsGoal,
    Transaction,
    User,
)

#: The version of this document's shape. Present so a file found on a disk in two years
#: can say what it is, and so a future importer can refuse one it does not understand.
FORMAT_VERSION = 1

#: What ships, table by table, column by column. Named one at a time rather than taken
#: from the model, so the next column somebody adds does not export itself.
TABLES: dict[str, tuple[type[Base], tuple[str, ...]]] = {
    "categories": (Category, ("id", "name", "kind", "color", "created_at")),
    "accounts": (
        Account,
        (
            "id", "name", "type", "currency", "opening_balance_cents",
            "opened_on", "archived_at", "created_at",
        ),
    ),
    "transactions": (
        Transaction,
        (
            "id", "kind", "account_id", "counter_account_id", "category_id",
            "recurring_template_id", "amount_cents", "currency", "base_amount_cents",
            "fx_rate", "description", "merchant", "occurred_on", "source",
            "raw_input", "llm_confidence", "created_at",
        ),
    ),
    "budgets": (Budget, ("id", "category_id", "month", "limit_cents", "created_at")),
    "savings_goals": (
        SavingsGoal,
        ("id", "name", "target_cents", "due_date", "archived_at", "created_at"),
    ),
    "goal_contributions": (
        GoalContribution,
        ("id", "goal_id", "amount_cents", "occurred_on", "created_at"),
    ),
    "recurring_templates": (
        RecurringTemplate,
        (
            "id", "name", "kind", "amount_cents", "cadence", "start_on", "end_on",
            "category_id", "account_id", "archived_at", "last_materialised_on", "created_at",
        ),
    ),
    "recurring_skips": (RecurringSkip, ("id", "template_id", "skip_on", "created_at")),
    "assets": (Asset, ("id", "name", "group", "archived_at", "created_at")),
    "asset_valuations": (
        AssetValuation,
        ("id", "asset_id", "valued_on", "value_cents", "created_at"),
    ),
    "notification_settings": (
        NotificationSetting,
        ("id", "kind", "enabled", "send_weekday", "send_hour", "last_sent_at", "created_at"),
    ),
    "daily_notes": (
        DailyNote,
        ("id", "note_date", "mood", "headline", "note", "context_snapshot", "created_at"),
    ),
    "advice_requests": (
        AdviceRequest,
        (
            "id", "question", "amount_cents", "verdict", "reasoning", "evidence",
            "context_snapshot", "user_followed", "created_at",
        ),
    ),
}  # fmt: skip

#: Tables that reach the user through a parent rather than carrying `user_id` themselves.
#: Declared rather than special-cased at the call site — the third one of these was
#: missed exactly because the first two were handled by name in an if/elif.
VIA_PARENT: dict[str, tuple[Any, Any]] = {
    "goal_contributions": (GoalContribution.goal_id, SavingsGoal),
    "recurring_skips": (RecurringSkip.template_id, RecurringTemplate),
    "asset_valuations": (AssetValuation.asset_id, Asset),
}

#: Columns on `users` that ship. `password_hash` is the obvious omission; the session,
#: OTP and OAuth tables are absent from `TABLES` entirely for the same reason.
USER_COLUMNS = (
    "id",
    "email",
    "currency",
    "timezone",
    "monthly_income_cents",
    "email_verified_at",
    "created_at",
)

#: Every column left out, named with a reason rather than merely missing — `test_export`
#: reads the models and asserts each column is in one list or the other, so adding one
#: fails the suite until somebody decides which it is.
EXCLUDED: dict[str, tuple[str, ...]] = {
    # A hash is still a credential — offline cracking is a real attack on a file somebody
    # has been handed — and it is of no use to the person exporting.
    "users": ("password_hash",),
    # `user_id` is the same value on every row and is already at the top of the document.
    # Only where the column exists: the tables in `VIA_PARENT` have no `user_id` at all.
    **{name: () if name in VIA_PARENT else ("user_id",) for name in TABLES},
}

#: Bookkeeping about how a model call was billed, not a fact about anybody's money. Left
#: out of both AI tables for the same reason.
_TOKEN_COLUMNS = ("model", "input_tokens", "output_tokens")
EXCLUDED["daily_notes"] = (*EXCLUDED["daily_notes"], *_TOKEN_COLUMNS)
EXCLUDED["advice_requests"] = (*EXCLUDED["advice_requests"], *_TOKEN_COLUMNS)


def _plain(value: Any) -> Any:
    """JSON-safe, and lossless for the types that carry money or time.

    `Decimal` becomes a string rather than a float: `fx_rate` is exact in the database and
    a float would round it, which is the one thing this file must not do to a number.
    """
    if isinstance(value, uuid.UUID):
        return str(value)
    if isinstance(value, dt.datetime):
        return value.isoformat()
    if isinstance(value, dt.date):
        return value.isoformat()
    if isinstance(value, decimal.Decimal):
        return str(value)
    return value


def build(db: Session, user: User, *, exported_at: dt.datetime) -> dict[str, Any]:
    """The whole document.

    `exported_at` is passed in rather than read from the clock here, so the caller owns
    the timestamp and this stays a pure function of the database.
    """
    document: dict[str, Any] = {
        "format": "frankly-export",
        "format_version": FORMAT_VERSION,
        "exported_at": exported_at.isoformat(),
        "user": {column: _plain(getattr(user, column)) for column in USER_COLUMNS},
    }
    for name, (model, columns) in TABLES.items():
        parent = VIA_PARENT.get(name)
        if parent is None:
            stmt = select(model).where(model.user_id == user.id)  # type: ignore[attr-defined]
        else:
            foreign_key, owner = parent
            stmt = select(model).where(
                foreign_key.in_(select(owner.id).where(owner.user_id == user.id))
            )
        # Deterministic order, so two exports of unchanged data are the same file and a
        # diff between them means something.
        stmt = stmt.order_by(model.created_at, model.id)  # type: ignore[attr-defined]
        document[name] = [
            {column: _plain(getattr(row, column)) for column in columns} for row in db.scalars(stmt)
        ]
    return document

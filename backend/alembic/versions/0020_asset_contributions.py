"""what you put into an asset, so a gain can be a gain rather than a value

Revision ID: 0020
Revises: 0019
Create Date: 2026-08-23

`asset_valuations` says what a thing is *worth*. Nothing said what it *cost*, so an
investment could be shown at €5,500 and never as "up €500". The difference between the
two is the whole of investment tracking, and it needs one more fact: money in and money
out.

**Deliberately not linked to an account.** A contribution here is cost basis and nothing
else — no aggregate reads it, no balance moves because of it, and net worth continues to
read valuations only. That is what makes it impossible to double-count: the cash side of
buying an investment is an ordinary entry the user already records however they record
it, and this table cannot interact with it. Linking the two would mean either inventing a
transfer whose far side is not an account, or writing an expense for money that was not
spent — one is unrepresentable in the schema and the other corrupts every spending figure.

**Signed by kind, not by sign**, matching every other money column here: `amount_cents`
stays a positive magnitude and the direction lives in `kind`. A withdrawal is money taken
back out, which lowers the basis; selling everything leaves a basis of zero rather than a
negative one, and the CHECK does not try to prevent that — an over-withdrawal is a real
thing a person can record and the honest response is to show it, not to refuse it.

Additive: a new table, no change to any existing one, nothing to backfill.
"""

from __future__ import annotations

import sqlalchemy as sa
from sqlalchemy.dialects import postgresql

from alembic import op

revision: str = "0020"
down_revision: str | None = "0019"
branch_labels: str | None = None
depends_on: str | None = None


def upgrade() -> None:
    op.create_table(
        "asset_contributions",
        sa.Column(
            "id",
            postgresql.UUID(as_uuid=True),
            primary_key=True,
            server_default=sa.text("gen_random_uuid()"),
        ),
        sa.Column(
            "asset_id",
            postgresql.UUID(as_uuid=True),
            sa.ForeignKey("assets.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("kind", sa.Text(), nullable=False),
        sa.Column("amount_cents", sa.BigInteger(), nullable=False),
        sa.Column("occurred_on", sa.Date(), nullable=False),
        sa.Column("note", sa.Text(), nullable=True),
        sa.Column(
            "created_at",
            sa.DateTime(timezone=True),
            nullable=False,
            server_default=sa.text("now()"),
        ),
        sa.CheckConstraint(
            "kind IN ('contribution','withdrawal')", name="ck_asset_contributions_kind"
        ),
        # A positive magnitude, as everywhere. Direction is the kind.
        sa.CheckConstraint("amount_cents > 0", name="ck_asset_contributions_amount_positive"),
    )
    # Every read is "everything for this asset, oldest first".
    op.create_index(
        "ix_asset_contributions_asset",
        "asset_contributions",
        ["asset_id", "occurred_on"],
    )


def downgrade() -> None:
    op.drop_index("ix_asset_contributions_asset", table_name="asset_contributions")
    op.drop_table("asset_contributions")

"""What an investment has actually done: what went in, what it is worth, the difference.

`assets` and `asset_valuations` could say a fund was worth €5,500. They could not say it
was **up €500**, because nothing recorded what went into it. `asset_contributions` is that
missing fact, and this turns the three into a return.

The arithmetic is deliberately the plain kind:

    basis  = Σ(contributions) − Σ(withdrawals)
    value  = the most recent valuation
    gain   = value − basis
    return = gain ÷ Σ(contributions)

Not time-weighted, not money-weighted, not annualised. Those are better measures of a
*manager*, and worse measures of the thing somebody actually wants to know, which is
"am I ahead, and by how much". They also all have edge cases — a zero-value period, a
withdrawal larger than the balance — where they produce a number that is technically
defined and means nothing. Simple subtraction has no such case.

**Two things this refuses to state.**

Return is `None` when nothing has been contributed, rather than zero or infinity. A
percentage needs something to be a percentage *of*, and an asset that was given to you or
whose cost you never recorded has no such denominator. Showing 0% would be a claim; the
absence is the truth.

Gain is `None` until the asset has been valued at least once. An unvalued asset with
€1,000 in it is not down €1,000 — it is unknown, and the difference matters.

**Nothing here is realised.** A gain is what the asset is worth on paper against what went
in. It is not income, it never reaches `safe_to_spend`, and it must not: a fund rising
does not give anybody more money to spend this month. Selling *is* income, and it is
recorded the way income always is — as a transaction against the account the money landed
in, plus a withdrawal here to lower the basis.
"""

from __future__ import annotations

import dataclasses
import datetime as dt
import uuid
from decimal import Decimal

from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.models import Asset, AssetContribution, AssetValuation

CONTRIBUTION = "contribution"
WITHDRAWAL = "withdrawal"


@dataclasses.dataclass(frozen=True)
class Position:
    """One asset, and what it has done."""

    asset_id: uuid.UUID
    name: str
    group: str
    #: Σ(contributions) − Σ(withdrawals). Can be negative once more has been taken out
    #: than was put in, which is a real position and is shown rather than clamped.
    basis_cents: int
    contributed_cents: int
    withdrawn_cents: int
    #: The latest stated value. None before anything has been said.
    value_cents: int | None
    last_valued_on: dt.date | None
    #: `value − basis`, or None while the asset has never been valued.
    gain_cents: int | None
    #: `gain ÷ contributed`, or None when nothing was contributed to divide by.
    return_fraction: float | None


@dataclasses.dataclass(frozen=True)
class Portfolio:
    """Every position, and the totals across them."""

    positions: list[Position]
    basis_cents: int
    contributed_cents: int
    withdrawn_cents: int
    #: Only the assets that have been valued. See `valued_positions`.
    value_cents: int
    gain_cents: int
    return_fraction: float | None
    #: How many positions are missing a valuation, so a total can say what it covers
    #: rather than quietly leaving them out. Same rule as `NetWorth.complete_from`.
    unvalued: int


def _sums(db: Session, asset_ids: list[uuid.UUID]) -> dict[uuid.UUID, tuple[int, int]]:
    """Per asset: (contributed, withdrawn). One grouped read, not one query per asset."""
    if not asset_ids:
        return {}
    rows = db.execute(
        select(
            AssetContribution.asset_id,
            AssetContribution.kind,
            func.coalesce(func.sum(AssetContribution.amount_cents), 0),
        )
        .where(AssetContribution.asset_id.in_(asset_ids))
        .group_by(AssetContribution.asset_id, AssetContribution.kind)
    ).all()
    out: dict[uuid.UUID, tuple[int, int]] = {}
    for asset_id, kind, total in rows:
        contributed, withdrawn = out.get(asset_id, (0, 0))
        if kind == CONTRIBUTION:
            out[asset_id] = (contributed + int(total), withdrawn)
        else:
            out[asset_id] = (contributed, withdrawn + int(total))
    return out


def _latest_values(
    db: Session, asset_ids: list[uuid.UUID], on: dt.date
) -> dict[uuid.UUID, tuple[int, dt.date]]:
    """The most recent valuation at or before `on`, per asset.

    `DISTINCT ON` rather than a correlated subquery per asset: this runs for every asset
    on a screen, against a database that sleeps, and the round trips are what cost.
    """
    if not asset_ids:
        return {}
    rows = db.execute(
        select(AssetValuation.asset_id, AssetValuation.value_cents, AssetValuation.valued_on)
        .where(AssetValuation.asset_id.in_(asset_ids), AssetValuation.valued_on <= on)
        .distinct(AssetValuation.asset_id)
        .order_by(AssetValuation.asset_id, AssetValuation.valued_on.desc())
    ).all()
    return {asset_id: (int(value), valued_on) for asset_id, value, valued_on in rows}


def _return_of(gain: int | None, contributed: int) -> float | None:
    """A percentage needs something to be a percentage of."""
    if gain is None or contributed <= 0:
        return None
    # Decimal for the division so a long-running position does not accumulate the
    # float error that would make a 12.00% return render as 11.999999%.
    return float(Decimal(gain) / Decimal(contributed))


def portfolio(
    db: Session, user_id: uuid.UUID, today: dt.date, *, group: str | None = None
) -> Portfolio:
    """Every unarchived asset of this user, as positions plus totals.

    Archived assets are excluded: archiving is how this app records a thing being sold or
    given away, so keeping it in a portfolio total would report money that is gone.
    """
    stmt = select(Asset).where(Asset.user_id == user_id, Asset.archived_at.is_(None))
    if group is not None:
        stmt = stmt.where(Asset.group == group)
    assets = list(db.scalars(stmt.order_by(Asset.created_at, Asset.id)))
    ids = [a.id for a in assets]

    sums = _sums(db, ids)
    values = _latest_values(db, ids, today)

    positions: list[Position] = []
    for asset in assets:
        contributed, withdrawn = sums.get(asset.id, (0, 0))
        basis = contributed - withdrawn
        valued = values.get(asset.id)
        value = valued[0] if valued else None
        gain = None if value is None else value - basis
        positions.append(
            Position(
                asset_id=asset.id,
                name=asset.name,
                group=asset.group,
                basis_cents=basis,
                contributed_cents=contributed,
                withdrawn_cents=withdrawn,
                value_cents=value,
                last_valued_on=valued[1] if valued else None,
                gain_cents=gain,
                return_fraction=_return_of(gain, contributed),
            )
        )

    # Totals cover only what has been valued. Adding an unvalued position's basis into
    # `value` would report it as worth exactly what was paid, which is a guess wearing a
    # figure's clothes — so it is excluded and counted instead.
    valued_positions = [p for p in positions if p.value_cents is not None]
    total_value = sum(p.value_cents or 0 for p in valued_positions)
    total_contributed = sum(p.contributed_cents for p in valued_positions)
    total_withdrawn = sum(p.withdrawn_cents for p in valued_positions)
    total_basis = total_contributed - total_withdrawn
    total_gain = total_value - total_basis

    return Portfolio(
        positions=positions,
        basis_cents=total_basis,
        contributed_cents=total_contributed,
        withdrawn_cents=total_withdrawn,
        value_cents=total_value,
        gain_cents=total_gain,
        return_fraction=_return_of(total_gain, total_contributed),
        unvalued=len(positions) - len(valued_positions),
    )

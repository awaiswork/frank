"""Assets and their valuations — what is owned that has no ledger.

Nothing here transacts. An asset is worth what its owner last said it was worth, and
net worth reads the most recent statement on or before whatever date is being asked
about, so a valuation entered late but dated correctly rewrites the trend from then.
"""

from __future__ import annotations

import datetime as dt
import uuid
from typing import Annotated

from fastapi import APIRouter, HTTPException, Query, status
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.deps import CurrentUser, DbSession, LedgerUpToDate, Today
from app.models import Asset, AssetContribution, AssetValuation
from app.schemas import (
    AssetContributionIn,
    AssetContributionOut,
    AssetCreate,
    AssetGroup,
    AssetOut,
    AssetUpdate,
    NetWorthOut,
    NetWorthPointOut,
    PortfolioOut,
    PositionOut,
    ValuationIn,
)
from app.services import investments
from app.services.networth import net_worth

router = APIRouter(prefix="/assets", tags=["assets"])


def _owned(db: Session, user_id: uuid.UUID, asset_id: uuid.UUID) -> Asset:
    asset = db.get(Asset, asset_id)
    if asset is None or asset.user_id != user_id:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Asset not found")
    return asset


def _latest(db: Session, asset_id: uuid.UUID) -> AssetValuation | None:
    return db.scalar(
        select(AssetValuation)
        .where(AssetValuation.asset_id == asset_id)
        .order_by(AssetValuation.valued_on.desc())
        .limit(1)
    )


def _out(db: Session, asset: Asset, today: dt.date) -> AssetOut:
    latest = _latest(db, asset.id)
    return AssetOut(
        id=asset.id,
        name=asset.name,
        group=asset.group,
        archived_at=asset.archived_at,
        value_cents=latest.value_cents if latest else None,
        last_valued_on=latest.valued_on if latest else None,
        days_since_valued=(today - latest.valued_on).days if latest else None,
    )


@router.get("", response_model=list[AssetOut])
def list_assets(
    user: CurrentUser,
    db: DbSession,
    today: Today,
    include_archived: bool = Query(default=False),
) -> list[AssetOut]:
    stmt = select(Asset).where(Asset.user_id == user.id)
    if not include_archived:
        stmt = stmt.where(Asset.archived_at.is_(None))
    return [_out(db, asset, today) for asset in db.scalars(stmt.order_by(Asset.name))]


@router.post("", response_model=AssetOut, status_code=status.HTTP_201_CREATED)
def create_asset(body: AssetCreate, user: CurrentUser, db: DbSession, today: Today) -> AssetOut:
    """Created with its first valuation, when there is one to state.

    `value_cents` is optional because an investment often begins as a cost with no value
    yet — money sent to a broker that has not reported back. Without it no valuation row
    is written, so the asset contributes nothing to net worth (`services/networth` starts
    an asset at its first valuation) and its gain reads as *unknown*, which is what it is.
    Reporting it as down everything put in would be a figure nobody stated.
    """
    asset = Asset(user_id=user.id, name=body.name.strip(), group=body.group)
    db.add(asset)
    try:
        db.flush()
    except IntegrityError as exc:
        db.rollback()
        raise HTTPException(
            status.HTTP_409_CONFLICT, "You already have something with that name"
        ) from exc

    if body.value_cents is not None:
        db.add(
            AssetValuation(
                asset_id=asset.id,
                valued_on=body.valued_on or today,
                value_cents=body.value_cents,
            )
        )
    db.commit()
    return _out(db, asset, today)


@router.post("/{asset_id}/valuations", response_model=AssetOut)
def add_valuation(
    asset_id: uuid.UUID, body: ValuationIn, user: CurrentUser, db: DbSession, today: Today
) -> AssetOut:
    """State what it is worth now — or what it was worth on some earlier day.

    Backdating is the point: net worth reads the most recent statement on or before
    each date, so saying today what a car was worth in March corrects March.
    """
    asset = _owned(db, user.id, asset_id)
    valued_on = body.valued_on or today

    existing = db.scalar(
        select(AssetValuation).where(
            AssetValuation.asset_id == asset.id, AssetValuation.valued_on == valued_on
        )
    )
    if existing is not None:
        # Saying it twice on one day means the second is the answer, not that both are.
        existing.value_cents = body.value_cents
    else:
        db.add(AssetValuation(asset_id=asset.id, valued_on=valued_on, value_cents=body.value_cents))
    db.commit()
    return _out(db, asset, today)


@router.get("/portfolio", response_model=PortfolioOut)
def portfolio(
    user: CurrentUser,
    db: DbSession,
    today: Today,
    group: Annotated[AssetGroup | None, Query()] = None,
) -> PortfolioOut:
    """What everything is worth against what went into it.

    Route order matters: this must stay above `/{asset_id}` or "portfolio" is read as an
    id. `/net-worth` below is in the same position for the same reason.

    A gain here is **on paper**. It never reaches income, spending or safe-to-spend, and
    it must not: a fund rising does not give anybody more money to spend this month.
    Selling is a different event and is recorded as one — a withdrawal here to lower the
    basis, and the cash as an ordinary transaction against the account it landed in.
    """
    found = investments.portfolio(db, user.id, today, group=group)
    return PortfolioOut(
        positions=[
            PositionOut(
                asset_id=p.asset_id,
                name=p.name,
                group=p.group,
                basis_cents=p.basis_cents,
                contributed_cents=p.contributed_cents,
                withdrawn_cents=p.withdrawn_cents,
                value_cents=p.value_cents,
                last_valued_on=p.last_valued_on,
                gain_cents=p.gain_cents,
                return_fraction=p.return_fraction,
            )
            for p in found.positions
        ],
        basis_cents=found.basis_cents,
        contributed_cents=found.contributed_cents,
        withdrawn_cents=found.withdrawn_cents,
        value_cents=found.value_cents,
        gain_cents=found.gain_cents,
        return_fraction=found.return_fraction,
        unvalued=found.unvalued,
    )


@router.get("/{asset_id}/contributions", response_model=list[AssetContributionOut])
def list_contributions(
    asset_id: uuid.UUID, user: CurrentUser, db: DbSession
) -> list[AssetContribution]:
    _owned(db, user.id, asset_id)
    return list(
        db.scalars(
            select(AssetContribution)
            .where(AssetContribution.asset_id == asset_id)
            .order_by(AssetContribution.occurred_on.desc(), AssetContribution.created_at.desc())
        )
    )


@router.post(
    "/{asset_id}/contributions",
    response_model=AssetContributionOut,
    status_code=status.HTTP_201_CREATED,
)
def add_contribution(
    asset_id: uuid.UUID,
    body: AssetContributionIn,
    user: CurrentUser,
    db: DbSession,
    today: Today,
) -> AssetContribution:
    """Money into this asset, or back out of it.

    **This is cost basis and nothing else.** No balance moves, no aggregate reads it, and
    net worth still reads valuations only — which is exactly what makes double-counting
    impossible. The cash side of buying an investment is an ordinary entry the user
    already records however they record it, and this table cannot interact with it.
    """
    _owned(db, user.id, asset_id)
    row = AssetContribution(
        asset_id=asset_id,
        kind=body.kind,
        amount_cents=body.amount_cents,
        occurred_on=body.occurred_on or today,
        note=(body.note or "").strip() or None,
    )
    db.add(row)
    db.commit()
    return row


@router.delete(
    "/{asset_id}/contributions/{contribution_id}", status_code=status.HTTP_204_NO_CONTENT
)
def delete_contribution(
    asset_id: uuid.UUID, contribution_id: uuid.UUID, user: CurrentUser, db: DbSession
) -> None:
    """Correcting one means deleting it and writing the right one, as with a valuation."""
    _owned(db, user.id, asset_id)
    row = db.get(AssetContribution, contribution_id)
    if row is None or row.asset_id != asset_id:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Contribution not found")
    db.delete(row)
    db.commit()


@router.patch("/{asset_id}", response_model=AssetOut)
def update_asset(
    asset_id: uuid.UUID, body: AssetUpdate, user: CurrentUser, db: DbSession, today: Today
) -> AssetOut:
    asset = _owned(db, user.id, asset_id)
    data = body.model_dump(exclude_unset=True)
    if "archived" in data and data["archived"] is not None:
        # Archiving is how something is sold: it counts up to here and not after, so
        # the trend falls on this date without any special case.
        asset.archived_at = dt.datetime.now(dt.UTC) if data["archived"] else None
    if data.get("name") is not None:
        asset.name = str(data["name"]).strip()
    if data.get("group") is not None:
        asset.group = str(data["group"])
    try:
        db.commit()
    except IntegrityError as exc:
        db.rollback()
        raise HTTPException(
            status.HTTP_409_CONFLICT, "You already have something with that name"
        ) from exc
    return _out(db, asset, today)


@router.delete("/{asset_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_asset(asset_id: uuid.UUID, user: CurrentUser, db: DbSession) -> None:
    """Removes it from history entirely — archive instead to record a sale."""
    asset = _owned(db, user.id, asset_id)
    db.delete(asset)
    db.commit()


@router.get("/net-worth", response_model=NetWorthOut, dependencies=[LedgerUpToDate])
def net_worth_series(
    user: CurrentUser,
    db: DbSession,
    today: Today,
    months: int = Query(default=12, ge=2, le=60),
) -> NetWorthOut:
    series = net_worth(db, user.id, today=today, months=months)
    return NetWorthOut(
        points=[
            NetWorthPointOut(
                on=point.on,
                accounts_cents=point.accounts_cents,
                assets_cents=point.assets_cents,
                total_cents=point.total_cents,
            )
            for point in series.points
        ],
        complete_from=series.complete_from,
    )

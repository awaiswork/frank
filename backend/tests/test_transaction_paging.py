"""A page of transactions has to admit that it is one.

`GET /transactions` has always been capped at `PAGE_SIZE`, and always returned a bare
array. The client asked for page 1, rendered what came back and stopped — so a month
with more than fifty entries showed its most recent fifty and looked like the whole
month. The CSV export beside it wrote the same rows out under the label "N transactions
in August", which was true about the array and false about the month.

Nothing errored, nothing logged, and every figure on screen was individually correct.
That is the shape of bug this app takes most seriously: a number stated confidently that
the app was not in a position to state.

The fix is a `total` counted over the filters rather than the page. These pin that it
means what it says — including on the boundary where a naive `len(items) == page_size`
check gets it wrong.
"""

from __future__ import annotations

import datetime as dt
import uuid

from fastapi.testclient import TestClient
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import Category, User
from app.routers.transactions import PAGE_SIZE
from tests.conftest import create_account, transaction

JUNE = dt.date(2026, 6, 1)


def _h(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


def _seed(db: Session, email: str, count: int, *, on: dt.date = JUNE) -> User:
    """`count` entries on one day, written straight to the session.

    Direct inserts rather than `count` POSTs: this needs more rows than a page holds and
    the write path is not what is under test.
    """
    # The client fixture shares this session, so the registered account is visible here.
    user = db.scalar(select(User).where(User.email == email))
    assert user is not None
    for i in range(count):
        db.add(
            transaction(
                user_id=user.id,
                kind="expense",
                amount_cents=100 + i,
                description=f"Entry {i:03d}",
                occurred_on=on,
                source="manual",
            )
        )
    db.flush()
    return user


def test_a_full_month_reports_its_real_size_not_its_page_size(
    client: TestClient, db: Session
) -> None:
    """The bug, stated directly. Sixty entries must not report as fifty."""
    token = create_account(client, "full@example.com")
    _seed(db, "full@example.com", PAGE_SIZE + 10)

    body = client.get("/transactions?month=2026-06", headers=_h(token)).json()
    assert len(body["items"]) == PAGE_SIZE
    assert body["total"] == PAGE_SIZE + 10
    assert body["has_more"] is True
    assert body["page_size"] == PAGE_SIZE


def test_the_second_page_continues_rather_than_repeats(client: TestClient, db: Session) -> None:
    token = create_account(client, "second@example.com")
    _seed(db, "second@example.com", PAGE_SIZE + 10)

    first = client.get("/transactions?month=2026-06&page=1", headers=_h(token)).json()
    second = client.get("/transactions?month=2026-06&page=2", headers=_h(token)).json()

    assert len(second["items"]) == 10
    assert second["has_more"] is False
    assert second["total"] == first["total"], "the total must not move between pages"

    ids = {t["id"] for t in first["items"]}
    assert ids.isdisjoint({t["id"] for t in second["items"]}), "pages overlap"
    assert len(ids | {t["id"] for t in second["items"]}) == first["total"]


def test_an_exactly_full_page_is_not_reported_as_having_more(
    client: TestClient, db: Session
) -> None:
    """The boundary a client-side `len(items) == page_size` check gets wrong.

    Exactly `PAGE_SIZE` entries fill page one with nothing behind it. Guessing from the
    length alone shows a "Show more" that returns an empty page — which is why
    `has_more` is derived on the side that knows the count.
    """
    token = create_account(client, "exact@example.com")
    _seed(db, "exact@example.com", PAGE_SIZE)

    body = client.get("/transactions?month=2026-06", headers=_h(token)).json()
    assert len(body["items"]) == PAGE_SIZE
    assert body["total"] == PAGE_SIZE
    assert body["has_more"] is False


def test_a_page_past_the_end_is_empty_and_says_so(client: TestClient, db: Session) -> None:
    """Not an error: a stale "Show more" is a mistimed request, not a broken one."""
    token = create_account(client, "past@example.com")
    _seed(db, "past@example.com", 3)

    body = client.get("/transactions?month=2026-06&page=9", headers=_h(token)).json()
    assert body["items"] == []
    assert body["total"] == 3
    assert body["has_more"] is False


def test_the_total_counts_the_same_rows_the_page_shows(client: TestClient, db: Session) -> None:
    """Every filter narrows both, or the total is a precise wrong number.

    A count computed with even slightly different filters is worse than no count: it
    reads as authoritative and sits directly under the list it disagrees with.
    """
    token = create_account(client, "filters@example.com")
    user = _seed(db, "filters@example.com", 5)
    db.add_all(
        [
            transaction(
                user_id=user.id,
                kind="expense",
                amount_cents=900,
                description="Coffee at Rosetta",
                merchant="Rosetta",
                occurred_on=JUNE,
                source="manual",
            ),
            transaction(
                user_id=user.id,
                kind="expense",
                amount_cents=900,
                description="Elsewhere",
                occurred_on=dt.date(2026, 5, 4),
                source="manual",
            ),
        ]
    )
    db.flush()

    everything = client.get("/transactions", headers=_h(token)).json()
    assert everything["total"] == 7

    june = client.get("/transactions?month=2026-06", headers=_h(token)).json()
    assert june["total"] == 6 == len(june["items"])

    searched = client.get("/transactions?month=2026-06&q=rosetta", headers=_h(token)).json()
    assert searched["total"] == 1 == len(searched["items"])

    other_month = client.get("/transactions?month=2026-05", headers=_h(token)).json()
    assert other_month["total"] == 1 == len(other_month["items"])


def test_the_total_narrows_with_a_category_too(client: TestClient, db: Session) -> None:
    token = create_account(client, "cat@example.com")
    user = _seed(db, "cat@example.com", 4)
    category = Category(user_id=user.id, name=f"Test {uuid.uuid4().hex[:6]}", kind="expense")
    db.add(category)
    db.flush()
    db.add(
        transaction(
            user_id=user.id,
            kind="expense",
            amount_cents=1500,
            description="Categorised",
            occurred_on=JUNE,
            category_id=category.id,
            source="manual",
        )
    )
    db.flush()

    body = client.get(
        f"/transactions?month=2026-06&category_id={category.id}", headers=_h(token)
    ).json()
    assert body["total"] == 1 == len(body["items"])
    assert body["items"][0]["description"] == "Categorised"


def test_an_empty_month_is_zero_rather_than_absent(client: TestClient) -> None:
    token = create_account(client, "empty@example.com")
    body = client.get("/transactions?month=2026-06", headers=_h(token)).json()
    assert body == {
        "items": [],
        "total": 0,
        "page": 1,
        "page_size": PAGE_SIZE,
        "has_more": False,
    }

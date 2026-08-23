"""Finding the subscriptions nobody declared — and refusing to invent any.

`recurring_templates` only knows what someone typed in, and the subscriptions people
forget are exactly the ones they never entered. They are already in the ledger.

The whole difficulty is telling a subscription from a habit. Groceries recur weekly too,
so a detector that keys on rhythm alone reports the weekly shop as a £68 subscription and
is noise nobody reads twice. The discriminator is the *amount* — a subscription charges
the same figure, a shop does not — and both tests have to pass.

Everything below is really one question asked from different angles: does this only claim
what the history actually supports? Half the tests exist to prove it stays quiet.
"""

from __future__ import annotations

import datetime as dt
import uuid

from sqlalchemy.orm import Session

from app.models import Account, RecurringTemplate, User
from app.services import detect
from tests.conftest import transaction

TODAY = dt.date(2026, 6, 15)


def _user(db: Session) -> User:
    user = User(email=f"{uuid.uuid4().hex}@ex.com", password_hash="x", currency="EUR")
    db.add(user)
    db.flush()
    return user


def _charges(
    db: Session,
    user: User,
    label: str,
    dates: list[dt.date],
    amounts: list[int] | int = 999,
    *,
    kind: str = "expense",
    template_id: uuid.UUID | None = None,
) -> None:
    values = amounts if isinstance(amounts, list) else [amounts] * len(dates)
    for on, cents in zip(dates, values, strict=True):
        db.add(
            transaction(
                user_id=user.id,
                kind=kind,
                amount_cents=cents,
                description=label,
                occurred_on=on,
                source="manual",
                recurring_template_id=template_id,
            )
        )
    db.flush()


def _monthly(count: int, day: int = 14, end: dt.date = TODAY) -> list[dt.date]:
    """`count` dates roughly a month apart, the last one just before today."""
    dates = []
    month, year = end.month, end.year
    for _ in range(count):
        dates.append(dt.date(year, month, day))
        month -= 1
        if month == 0:
            month, year = 12, year - 1
    return sorted(dates)


def _labels(db: Session, user: User) -> dict[str, detect.Detected]:
    return {d.label: d for d in detect.find(db, user.id, TODAY)}


# --- what it should find -----------------------------------------------------


def test_a_monthly_charge_at_the_same_price_is_found(db: Session) -> None:
    user = _user(db)
    _charges(db, user, "Netflix", _monthly(6), 1099)

    found = _labels(db, user)["netflix"]
    assert found.cadence == "monthly"
    assert found.occurrences == 6
    assert found.amount_cents == 1099
    assert found.next_expected_on > found.last_on


def test_the_amount_reported_is_the_latest_not_the_average(db: Session) -> None:
    """It is what will be charged next, which is the only figure worth acting on.

    An average over a repriced subscription is a number that was never charged and never
    will be.
    """
    user = _user(db)
    _charges(db, user, "Spotify", _monthly(4), [999, 999, 1099, 1099])
    assert _labels(db, user)["spotify"].amount_cents == 1099


def test_a_weekly_and_a_yearly_repeat_are_both_recognised(db: Session) -> None:
    user = _user(db)
    weekly = [TODAY - dt.timedelta(days=7 * i) for i in range(5)]
    _charges(db, user, "Gym", weekly, 1500)
    yearly = [TODAY - dt.timedelta(days=365 * i) for i in range(3)]
    _charges(db, user, "Domain", yearly, 1200)

    found = _labels(db, user)
    assert found["gym"].cadence == "weekly"
    assert found["domain"].cadence == "yearly"


def test_biggest_first_because_that_is_what_the_screen_is_for(db: Session) -> None:
    user = _user(db)
    _charges(db, user, "Small", _monthly(4), 199)
    _charges(db, user, "Large", _monthly(4), 4999)
    assert [d.label for d in detect.find(db, user.id, TODAY)] == ["large", "small"]


# --- what it must stay quiet about -------------------------------------------


def test_a_weekly_shop_is_not_a_subscription(db: Session) -> None:
    """The test that decides whether this feature is useful or noise.

    Groceries have a perfect weekly rhythm. Only the amount tells them apart.
    """
    user = _user(db)
    weekly = [TODAY - dt.timedelta(days=7 * i) for i in range(6)]
    _charges(db, user, "Tesco", weekly, [4210, 6790, 3155, 8820, 5140, 7020])
    assert "tesco" not in _labels(db, user)


def test_two_charges_are_not_a_pattern(db: Session) -> None:
    """Any two dates describe an interval. Three is the first number that can be wrong."""
    user = _user(db)
    _charges(db, user, "Twice", _monthly(2), 999)
    assert _labels(db, user) == {}


def test_one_regular_stretch_does_not_certify_an_irregular_series(db: Session) -> None:
    """Every gap has to fit, not the average.

    5, 55, 30, 30 averages to 30 and would pass a mean test while being somewhere
    somebody shops erratically.
    """
    user = _user(db)
    base = dt.date(2026, 2, 1)
    dates = [base, base + dt.timedelta(days=5), base + dt.timedelta(days=60)]
    dates += [dates[-1] + dt.timedelta(days=30), dates[-1] + dt.timedelta(days=60)]
    _charges(db, user, "Erratic", sorted(dates), 999)
    assert "erratic" not in _labels(db, user)


def test_a_cancelled_subscription_stops_being_suggested(db: Session) -> None:
    """Offering to set up something that already stopped is worse than saying nothing."""
    user = _user(db)
    old_end = TODAY - dt.timedelta(days=150)
    _charges(db, user, "Cancelled", _monthly(5, end=old_end), 999)
    assert "cancelled" not in _labels(db, user)


def test_a_declared_template_is_not_suggested_back(db: Session) -> None:
    """The rows a template generated must not re-suggest the template that made them."""
    user = _user(db)
    template = RecurringTemplate(
        user_id=user.id,
        name="Rent",
        kind="expense",
        amount_cents=95000,
        cadence="monthly",
        start_on=dt.date(2026, 1, 1),
    )
    db.add(template)
    db.flush()
    _charges(db, user, "Rent", _monthly(5), 95000, template_id=template.id)
    assert "rent" not in _labels(db, user)


def test_a_template_added_after_the_fact_still_silences_it(db: Session) -> None:
    """The older charges are ordinary rows carrying no template id — the name catches
    them, so declaring a subscription makes the suggestion go away as it should."""
    user = _user(db)
    _charges(db, user, "Netflix", _monthly(5), 1099)
    assert "netflix" in _labels(db, user)

    db.add(
        RecurringTemplate(
            user_id=user.id,
            name="netflix",  # casing and spacing must not matter
            kind="expense",
            amount_cents=1099,
            cadence="monthly",
            start_on=dt.date(2026, 1, 1),
        )
    )
    db.flush()
    assert "netflix" not in _labels(db, user)


def test_income_is_not_offered_as_a_subscription(db: Session) -> None:
    """A salary is a perfect monthly repeat at a steady figure, and is not a bill.

    Filtered by an allow-list on kind, like every other direction filter here.
    """
    user = _user(db)
    _charges(db, user, "Salary", _monthly(6), 300000, kind="income")
    assert _labels(db, user) == {}


def test_a_transfer_is_never_a_subscription(db: Session) -> None:
    """A standing order into savings is the most regular, most identical repeat there is.

    It is also not a cost, and suggesting it as a subscription would invite someone to
    forecast their own savings as a bill against safe-to-spend.
    """
    user = _user(db)
    current = Account(
        user_id=user.id,
        name="Current",
        type="current",
        currency="EUR",
        opening_balance_cents=0,
        opened_on=dt.date(2025, 1, 1),
    )
    savings = Account(
        user_id=user.id,
        name="Savings",
        type="savings",
        currency="EUR",
        opening_balance_cents=0,
        opened_on=dt.date(2025, 1, 1),
    )
    db.add_all([current, savings])
    db.flush()
    for on in _monthly(6):
        db.add(
            transaction(
                user_id=user.id,
                kind="transfer",
                amount_cents=20000,
                description="To savings",
                occurred_on=on,
                source="manual",
                account_id=current.id,
                counter_account_id=savings.id,
            )
        )
    db.flush()
    assert _labels(db, user) == {}


def test_two_charges_on_one_day_are_not_a_zero_day_cadence(db: Session) -> None:
    """A same-day pair is one event seen twice, and a gap of zero fits no cadence."""
    user = _user(db)
    dates = _monthly(4)
    _charges(db, user, "Doubled", [*dates, dates[-1]], 999)
    found = _labels(db, user)
    # It is still a monthly subscription; the duplicate day must not disqualify it.
    assert found["doubled"].cadence == "monthly"


def test_a_repricing_beyond_tolerance_is_not_the_same_thing(db: Session) -> None:
    user = _user(db)
    _charges(db, user, "Wildly", _monthly(4), [999, 999, 999, 4999])
    assert "wildly" not in _labels(db, user)


def test_one_users_repeats_are_not_offered_to_another(db: Session) -> None:
    alice, bob = _user(db), _user(db)
    _charges(db, alice, "Netflix", _monthly(5), 1099)
    assert "netflix" in _labels(db, alice)
    assert _labels(db, bob) == {}


def test_an_empty_ledger_says_nothing(db: Session) -> None:
    assert detect.find(db, _user(db).id, TODAY) == []

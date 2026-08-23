"""What an investment did, and the figures this refuses to state.

`asset_valuations` could say a fund was worth €5,500. Nothing said what went into it, so
it could never say **up €500**. `asset_contributions` is that missing fact.

The whole risk in this feature is one mistake: letting a paper gain reach income. A fund
rising does not give anybody more money to spend this month, and a house price increasing
must never move safe-to-spend. Several tests below exist only to hold that line.

The second risk is quieter — stating a return that has no meaning. A percentage needs
something to be a percentage *of*, and a gain needs a valuation to be measured against.
Where either is missing the answer is an absence, not a zero.
"""

from __future__ import annotations

import datetime as dt

from fastapi.testclient import TestClient
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import User
from app.services import investments
from app.services.aggregates import month_totals, safe_to_spend
from tests.conftest import create_account

TODAY = dt.date(2026, 6, 15)
JUNE = dt.date(2026, 6, 1)


def _h(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


def _user(db: Session, email: str) -> User:
    user = db.scalar(select(User).where(User.email == email))
    assert user is not None
    return user


def _asset(client: TestClient, token: str, name: str, value: int, group: str = "investment") -> str:
    made = client.post(
        "/assets",
        headers=_h(token),
        json={"name": name, "group": group, "value_cents": value, "valued_on": "2026-06-10"},
    )
    assert made.status_code == 201, made.text
    return str(made.json()["id"])


def _put_in(
    client: TestClient, token: str, asset: str, cents: int, kind: str = "contribution"
) -> dict[str, object]:
    res = client.post(
        f"/assets/{asset}/contributions",
        headers=_h(token),
        json={"kind": kind, "amount_cents": cents, "occurred_on": "2026-06-01"},
    )
    assert res.status_code == 201, res.text
    return dict(res.json())


def _positions(db: Session, user: User) -> dict[str, investments.Position]:
    return {p.name: p for p in investments.portfolio(db, user.id, TODAY).positions}


# --- what it computes --------------------------------------------------------


def test_a_gain_is_value_minus_what_went_in(client: TestClient, db: Session) -> None:
    token = create_account(client, "gain@example.com")
    user = _user(db, "gain@example.com")
    asset = _asset(client, token, "Index fund", 550_000)
    _put_in(client, token, asset, 500_000)

    position = _positions(db, user)["Index fund"]
    assert position.basis_cents == 500_000
    assert position.value_cents == 550_000
    assert position.gain_cents == 50_000
    assert position.return_fraction == 0.1


def test_a_withdrawal_lowers_the_basis_rather_than_the_value(
    client: TestClient, db: Session
) -> None:
    """Taking money out does not make the remaining holding worth less."""
    token = create_account(client, "wd@example.com")
    user = _user(db, "wd@example.com")
    asset = _asset(client, token, "Fund", 300_000)
    _put_in(client, token, asset, 500_000)
    _put_in(client, token, asset, 200_000, kind="withdrawal")

    position = _positions(db, user)["Fund"]
    assert position.contributed_cents == 500_000
    assert position.withdrawn_cents == 200_000
    assert position.basis_cents == 300_000
    assert position.gain_cents == 0, "worth exactly what is left in it"


def test_a_loss_is_reported_as_a_loss(client: TestClient, db: Session) -> None:
    token = create_account(client, "loss@example.com")
    user = _user(db, "loss@example.com")
    asset = _asset(client, token, "Car", 800_000, group="physical")
    _put_in(client, token, asset, 1_200_000)

    position = _positions(db, user)["Car"]
    assert position.gain_cents == -400_000
    assert position.return_fraction is not None and position.return_fraction < 0


def test_the_portfolio_totals_its_positions(client: TestClient, db: Session) -> None:
    token = create_account(client, "total@example.com")
    user = _user(db, "total@example.com")
    a = _asset(client, token, "Fund A", 110_000)
    b = _asset(client, token, "Fund B", 180_000)
    _put_in(client, token, a, 100_000)
    _put_in(client, token, b, 200_000)

    found = investments.portfolio(db, user.id, TODAY)
    assert found.contributed_cents == 300_000
    assert found.value_cents == 290_000
    assert found.gain_cents == -10_000
    assert found.unvalued == 0


# --- what it refuses to state ------------------------------------------------


def test_a_return_needs_something_to_be_a_percentage_of(client: TestClient, db: Session) -> None:
    """An inherited asset has a value and no cost. 0% would be a claim; None is the truth."""
    token = create_account(client, "nopct@example.com")
    user = _user(db, "nopct@example.com")
    _asset(client, token, "Inherited flat", 25_000_000, group="physical")

    position = _positions(db, user)["Inherited flat"]
    assert position.contributed_cents == 0
    assert position.return_fraction is None
    assert position.gain_cents == 25_000_000


def test_an_unvalued_asset_is_unknown_rather_than_down_everything(
    client: TestClient, db: Session
) -> None:
    """€1,000 in something never valued is not a €1,000 loss."""
    token = create_account(client, "unvalued@example.com")
    user = _user(db, "unvalued@example.com")
    made = client.post(
        "/assets", headers=_h(token), json={"name": "New fund", "group": "investment"}
    )
    assert made.status_code == 201, made.text
    _put_in(client, token, str(made.json()["id"]), 100_000)

    position = _positions(db, user)["New fund"]
    assert position.value_cents is None
    assert position.gain_cents is None
    assert position.return_fraction is None


def test_an_unvalued_position_is_counted_out_of_the_totals_and_reported(
    client: TestClient, db: Session
) -> None:
    """Adding its basis into `value` would report it as worth exactly what was paid —
    a guess wearing a figure's clothes. Excluded, and said so."""
    token = create_account(client, "mixed@example.com")
    user = _user(db, "mixed@example.com")
    valued = _asset(client, token, "Valued", 110_000)
    _put_in(client, token, valued, 100_000)
    unvalued = client.post(
        "/assets", headers=_h(token), json={"name": "Silent", "group": "investment"}
    ).json()["id"]
    _put_in(client, token, str(unvalued), 900_000)

    found = investments.portfolio(db, user.id, TODAY)
    assert found.unvalued == 1
    assert found.contributed_cents == 100_000, "the silent one is out of the totals"
    assert found.gain_cents == 10_000


# --- the line that must not be crossed ---------------------------------------


def test_a_paper_gain_is_not_income(client: TestClient, db: Session) -> None:
    """The most expensive mistake this feature could make.

    A fund rising does not give anybody more money to spend this month, and a house price
    increasing must not move safe-to-spend by a cent.
    """
    token = create_account(client, "paper@example.com")
    user = _user(db, "paper@example.com")
    client.patch("/me", headers=_h(token), json={"monthly_income_cents": 300_000})
    db.refresh(user)

    before = safe_to_spend(db, user.id, 300_000, JUNE, today=TODAY)
    asset = _asset(client, token, "Big fund", 10_000_000)
    _put_in(client, token, asset, 1_000_000)
    after = safe_to_spend(db, user.id, 300_000, JUNE, today=TODAY)

    assert after.safe_to_spend_cents == before.safe_to_spend_cents
    totals = month_totals(db, user.id, JUNE)
    assert (totals.income_cents, totals.spent_cents) == (0, 0)


def test_a_contribution_moves_no_balance_and_no_spending_figure(
    client: TestClient, db: Session
) -> None:
    """Cost basis is isolated by design — that is what makes double-counting impossible.

    The cash side of buying an investment is an ordinary entry the user already records;
    if this table also moved money the two would count the same event twice.
    """
    token = create_account(client, "iso@example.com")
    user = _user(db, "iso@example.com")
    account = client.post(
        "/accounts",
        headers=_h(token),
        json={"name": "Current", "type": "current", "opening_balance_cents": 500_000},
    )
    assert account.status_code == 201, account.text
    asset = _asset(client, token, "Fund", 100_000)
    _put_in(client, token, asset, 100_000)

    balances = client.get("/accounts", headers=_h(token)).json()
    assert balances["accounts"][0]["balance_cents"] == 500_000, "no balance moved"
    assert month_totals(db, user.id, JUNE).entry_count == 0


def test_an_archived_asset_leaves_the_portfolio(client: TestClient, db: Session) -> None:
    """Archiving is how a sale is recorded, so keeping it would report money that is gone."""
    token = create_account(client, "sold@example.com")
    user = _user(db, "sold@example.com")
    asset = _asset(client, token, "Sold fund", 550_000)
    _put_in(client, token, asset, 500_000)
    assert "Sold fund" in _positions(db, user)

    client.patch(f"/assets/{asset}", headers=_h(token), json={"archived": True})
    assert _positions(db, user) == {}


# --- the endpoint ------------------------------------------------------------


def test_the_portfolio_endpoint_answers_with_positions_and_totals(client: TestClient) -> None:
    token = create_account(client, "api@example.com")
    asset = _asset(client, token, "Fund", 110_000)
    _put_in(client, token, asset, 100_000)

    body = client.get("/assets/portfolio", headers=_h(token)).json()
    assert body["gain_cents"] == 10_000
    assert body["positions"][0]["name"] == "Fund"
    assert body["positions"][0]["return_fraction"] == 0.1


def test_the_portfolio_can_be_narrowed_to_one_group(client: TestClient) -> None:
    token = create_account(client, "group@example.com")
    _asset(client, token, "Fund", 110_000, group="investment")
    _asset(client, token, "Car", 500_000, group="physical")

    body = client.get("/assets/portfolio?group=investment", headers=_h(token)).json()
    assert [p["name"] for p in body["positions"]] == ["Fund"]


def test_portfolio_is_not_read_as_an_asset_id(client: TestClient) -> None:
    """Route order: `/portfolio` must stay above `/{asset_id}`."""
    token = create_account(client, "route@example.com")
    assert client.get("/assets/portfolio", headers=_h(token)).status_code == 200


def test_contributions_can_be_listed_and_removed(client: TestClient) -> None:
    token = create_account(client, "crud@example.com")
    asset = _asset(client, token, "Fund", 110_000)
    made = _put_in(client, token, asset, 100_000)

    listed = client.get(f"/assets/{asset}/contributions", headers=_h(token)).json()
    assert [r["amount_cents"] for r in listed] == [100_000]

    gone = client.delete(f"/assets/{asset}/contributions/{made['id']}", headers=_h(token))
    assert gone.status_code == 204
    assert client.get(f"/assets/{asset}/contributions", headers=_h(token)).json() == []


def test_an_amount_is_a_positive_magnitude(client: TestClient) -> None:
    """Direction lives in `kind`, as it does on every money column here."""
    token = create_account(client, "sign@example.com")
    asset = _asset(client, token, "Fund", 110_000)
    for bad in (0, -500):
        res = client.post(
            f"/assets/{asset}/contributions",
            headers=_h(token),
            json={"amount_cents": bad},
        )
        assert res.status_code == 422, f"{bad} was accepted"


def test_someone_elses_asset_is_not_found(client: TestClient) -> None:
    alice = create_account(client, "alice-inv@example.com")
    bob = create_account(client, "bob-inv@example.com")
    hers = _asset(client, alice, "Her fund", 100_000)

    assert (
        client.post(
            f"/assets/{hers}/contributions", headers=_h(bob), json={"amount_cents": 100}
        ).status_code
        == 404
    )
    assert client.get(f"/assets/{hers}/contributions", headers=_h(bob)).status_code == 404


def test_one_users_portfolio_holds_nobody_else(client: TestClient) -> None:
    alice = create_account(client, "alice-pf@example.com")
    bob = create_account(client, "bob-pf@example.com")
    _asset(client, alice, "Her fund", 100_000)

    assert client.get("/assets/portfolio", headers=_h(bob)).json()["positions"] == []


def test_the_month_totals_are_what_the_month_did_not_a_forecast(
    client: TestClient, db: Session
) -> None:
    """Income, spending, and the difference — with nothing modelled.

    Deliberately not `safe_to_spend`, which subtracts budgets still unspent and money set
    aside for goals. Someone asking what August actually did wants the two figures.
    """
    token = create_account(client, "totals@example.com")
    user = _user(db, "totals@example.com")
    for kind, cents, desc in (
        ("income", 300_000, "Salary"),
        ("expense", 42_10, "Tesco"),
        ("expense", 95_000, "Rent"),
        ("refund", 12_00, "Returned"),
    ):
        res = client.post(
            "/transactions",
            headers=_h(token),
            json={
                "kind": kind,
                "amount_cents": cents,
                "description": desc,
                "occurred_on": "2026-06-05",
            },
        )
        assert res.status_code == 201, res.text

    totals = month_totals(db, user.id, JUNE)
    assert totals.income_cents == 300_000
    # A refund gives spending back, so it subtracts — the same signed sum every other
    # spending figure uses.
    assert totals.spent_cents == 42_10 + 95_000 - 12_00
    assert totals.net_cents == totals.income_cents - totals.spent_cents
    assert totals.entry_count == 4


def test_month_totals_ignore_transfers_and_corrections(client: TestClient, db: Session) -> None:
    """Moving your own money is not a month that went well, and neither is a correction."""
    token = create_account(client, "quiet@example.com")
    user = _user(db, "quiet@example.com")
    first = client.post(
        "/accounts",
        headers=_h(token),
        json={"name": "A", "type": "current", "opening_balance_cents": 500_000},
    ).json()["id"]
    second = client.post(
        "/accounts",
        headers=_h(token),
        json={"name": "B", "type": "savings", "opening_balance_cents": 0},
    ).json()["id"]

    client.post(
        "/transactions",
        headers=_h(token),
        json={
            "kind": "transfer",
            "amount_cents": 100_000,
            "description": "To savings",
            "occurred_on": "2026-06-05",
            "account_id": first,
            "counter_account_id": second,
        },
    )
    client.post(
        f"/accounts/{first}/reconcile",
        headers=_h(token),
        json={"actual_balance_cents": 399_000, "occurred_on": "2026-06-06"},
    )

    totals = month_totals(db, user.id, JUNE)
    assert (totals.income_cents, totals.spent_cents, totals.entry_count) == (0, 0, 0)


def test_the_summary_endpoint_carries_the_totals(client: TestClient) -> None:
    token = create_account(client, "sumapi@example.com")
    client.post(
        "/transactions",
        headers=_h(token),
        json={"amount_cents": 4210, "description": "Tesco", "occurred_on": "2026-06-05"},
    )
    body = client.get("/insights/summary?month=2026-06", headers=_h(token)).json()
    assert body["totals"]["spent_cents"] == 4210
    assert body["totals"]["net_cents"] == -4210
    assert body["totals"]["entry_count"] == 1

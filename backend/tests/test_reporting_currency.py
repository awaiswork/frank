"""The reporting currency: what it is allowed to be, and when it is allowed to change.

`users.currency` is not a display preference. It is the unit that every stored
`base_amount_cents` is denominated in, frozen at write time by `services/money.in_base`
and never recomputed — which is exactly what makes historical totals stable when a rate
moves, and exactly what makes changing the currency afterwards a silent corruption.

Nothing on a transaction row records which base it was written under. So a ledger built
in euros and then switched to pounds has one column holding both, every report sums it,
and no figure anywhere can tell. There is no error, no flag, and no way back. The only
defence is refusing the change, which is what these pin.

The mirror-image failure is accepting a currency at all that we cannot price against.
`min_length=3` let `"XYZ"` through to become someone's reporting currency, after which
every foreign entry raises `NoRate` — see `core/currencies` for why the accepted set is
the one the ECB publishes rather than all of ISO 4217.
"""

from __future__ import annotations

from fastapi.testclient import TestClient

from app.core.currencies import SUPPORTED, ZERO_DECIMAL
from tests.conftest import create_account


def _h(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


def test_a_fresh_account_may_choose_its_currency(client: TestClient) -> None:
    """Before anything is denominated in it, the currency is free to set."""
    token = create_account(client, "fresh@example.com")
    assert client.get("/me", headers=_h(token)).json()["currency"] == "EUR"

    res = client.patch("/me", headers=_h(token), json={"currency": "GBP"})
    assert res.status_code == 200, res.text
    assert res.json()["currency"] == "GBP"

    # And again — still nothing on file that depends on the answer.
    assert client.patch("/me", headers=_h(token), json={"currency": "usd"}).json()["currency"] == (
        "USD"
    )


def test_a_currency_is_normalised_to_upper_case(client: TestClient) -> None:
    token = create_account(client, "lower@example.com")
    assert client.patch("/me", headers=_h(token), json={"currency": "gbp"}).json()["currency"] == (
        "GBP"
    )


def test_a_currency_we_cannot_price_against_is_refused(client: TestClient) -> None:
    """`min_length=3` is not a currency check. This is what it was missing.

    A code outside the published set is not merely cosmetic: it makes every foreign
    transaction unenterable, because `in_base` has no rate to reach it by.
    """
    token = create_account(client, "bogus@example.com")
    for code in ("XYZ", "ZZZ", "###"):
        res = client.patch("/me", headers=_h(token), json={"currency": code})
        assert res.status_code == 422, f"{code} was accepted"
    assert client.get("/me", headers=_h(token)).json()["currency"] == "EUR"


def test_the_currency_is_fixed_once_a_transaction_exists(client: TestClient) -> None:
    """The whole point. One entry on file and the unit is settled.

    Without this the ledger below would hold `base_amount_cents` in euros for the first
    row and pounds for everything after, and `spend_by_category` would add them up.
    """
    token = create_account(client, "ledger@example.com")
    made = client.post(
        "/transactions",
        headers=_h(token),
        json={"amount_cents": 12_00, "description": "Coffee", "occurred_on": "2026-08-01"},
    )
    assert made.status_code == 201, made.text

    refused = client.patch("/me", headers=_h(token), json={"currency": "GBP"})
    assert refused.status_code == 409, refused.text
    assert "EUR" in refused.json()["detail"]
    assert client.get("/me", headers=_h(token)).json()["currency"] == "EUR"


def test_the_currency_is_fixed_once_an_account_exists(client: TestClient) -> None:
    """An account is committed to the answer before any money moves through it.

    `routers/accounts._require_own_currency` pins `accounts.currency` to the user's at
    creation, so an empty account is already a row denominated in it.
    """
    token = create_account(client, "acct@example.com")
    made = client.post(
        "/accounts",
        headers=_h(token),
        json={"name": "Current", "type": "current", "opening_balance_cents": 0},
    )
    assert made.status_code == 201, made.text

    refused = client.patch("/me", headers=_h(token), json={"currency": "GBP"})
    assert refused.status_code == 409, refused.text


def test_restating_the_same_currency_is_never_refused(client: TestClient) -> None:
    """The guard is about *changing* the unit, not about touching the field.

    A client that PATCHes the whole settings form back — currency included, unchanged —
    must not be told its own currency is a conflict.
    """
    token = create_account(client, "same@example.com")
    client.post(
        "/transactions",
        headers=_h(token),
        json={"amount_cents": 5_00, "description": "Tea", "occurred_on": "2026-08-01"},
    )
    for sent in ("EUR", "eur"):
        res = client.patch("/me", headers=_h(token), json={"currency": sent})
        assert res.status_code == 200, res.text
        assert res.json()["currency"] == "EUR"


def test_the_guard_does_not_block_the_other_settings(client: TestClient) -> None:
    """Timezone and income stay editable for the whole life of the account."""
    token = create_account(client, "other@example.com")
    client.post(
        "/transactions",
        headers=_h(token),
        json={"amount_cents": 5_00, "description": "Tea", "occurred_on": "2026-08-01"},
    )
    res = client.patch(
        "/me",
        headers=_h(token),
        json={"timezone": "Europe/Helsinki", "monthly_income_cents": 300_000},
    )
    assert res.status_code == 200, res.text
    assert res.json()["timezone"] == "Europe/Helsinki"
    assert res.json()["monthly_income_cents"] == 300_000


def test_every_supported_currency_is_a_three_letter_code() -> None:
    """The set feeds a `Field(min_length=3, max_length=3)`, so a typo here is a 422.

    Asserted as a property of the list rather than by listing it twice, which would
    only prove the copy matches the copy.
    """
    assert SUPPORTED, "the supported set must not be empty"
    assert all(len(code) == 3 and code.isalpha() and code.isupper() for code in SUPPORTED)
    assert "EUR" in SUPPORTED, "the default reporting currency must be settable"


def test_a_currency_with_no_minor_unit_is_refused_not_mangled(client: TestClient) -> None:
    """Every money column here is integer cents, and a yen has no cents.

    Accepting JPY would store ¥1,200 as either 120000 or 1200 and render it as
    ¥1,200.00 or ¥12.00 — wrong either way, with nothing on the row to say which. The
    honest answer until a minor-unit exponent exists is to refuse, so this pins that the
    refusal is deliberate rather than an oversight in the list.
    """
    token = create_account(client, "yen@example.com")
    for code in ZERO_DECIMAL:
        res = client.patch("/me", headers=_h(token), json={"currency": code})
        assert res.status_code == 422, f"{code} was accepted despite having no minor unit"
    assert not (SUPPORTED & ZERO_DECIMAL)


def test_me_says_whether_the_currency_is_still_changeable(client: TestClient) -> None:
    """`currency_locked` is the same rule the 409 enforces, told to the client up front.

    Without it the settings screen has to guess from whatever rows it happens to hold —
    and the obvious guess, "any transaction this month", reads a ledger of older entries
    as empty and offers a change that is certain to be refused.
    """
    token = create_account(client, "locked@example.com")
    assert client.get("/me", headers=_h(token)).json()["currency_locked"] is False

    # Deliberately last month: a client-side check scoped to the current month would
    # still say False here, which is exactly the divergence this field removes.
    client.post(
        "/transactions",
        headers=_h(token),
        json={"amount_cents": 9_00, "description": "Bus", "occurred_on": "2020-01-15"},
    )
    assert client.get("/me", headers=_h(token)).json()["currency_locked"] is True

    # And the field agrees with what the write path actually does.
    assert client.patch("/me", headers=_h(token), json={"currency": "GBP"}).status_code == 409


def test_patch_me_reports_the_lock_it_just_created(client: TestClient) -> None:
    """PATCH answers with the same shape as GET, including a lock the caller just set.

    The settings screen writes `setUser` straight from this response, so a PATCH that
    reported the pre-write value would leave a stale picker on screen.
    """
    token = create_account(client, "patchlock@example.com")
    set_it = client.patch("/me", headers=_h(token), json={"currency": "GBP"})
    assert set_it.json() == {**set_it.json(), "currency": "GBP", "currency_locked": False}

    client.post(
        "/accounts",
        headers=_h(token),
        json={"name": "Current", "type": "current", "opening_balance_cents": 0},
    )
    after = client.patch("/me", headers=_h(token), json={"monthly_income_cents": 100_000})
    assert after.json()["currency_locked"] is True

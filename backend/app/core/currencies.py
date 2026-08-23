"""Which reporting currencies this app will accept, and why the list is this one.

The boundary is not "every ISO 4217 code". It is **the currencies we can convert
into**, which is the set the ECB publishes reference rates for and Frankfurter serves
(`services/fx.py`). Accepting a base currency outside it would let someone record a
foreign transaction that has no honest conversion available — `services.money.in_base`
would raise `NoRate` on every entry that was not already in their own currency, which
is a broken account rather than a graceful degradation.

So the rule is: **a reporting currency is one we can price other money against.** The
list moves when the ECB's does, which is roughly never.

The frontend keeps its own copy for rendering (`lib/money.ts`). That duplication is
deliberate and safe in one direction: a code this list accepts but the client has no
symbol for renders as its ISO code, which is the honest fallback `formatForeign` already
uses. A symbol it does not know is never guessed.
"""

from __future__ import annotations

#: Currencies with no minor unit. A yen is not a hundred of anything, so ¥1,200 has no
#: representation in a ledger whose every money column is integer *cents* — it would be
#: stored as 120000 and rendered as ¥1,200.00, or stored as 1200 and rendered as ¥12.00.
#: Both are wrong, and neither is detectable from the row.
#:
#: Supporting them properly means a minor-unit exponent per currency threaded through
#: every write, every format and every parse. That is a real piece of work, not a lookup
#: table, so until it is done these are **refused rather than rendered wrongly** — the
#: same choice `in_base` makes when no rate covers a date. Listed by name rather than
#: quietly omitted, so the reason survives.
ZERO_DECIMAL: frozenset[str] = frozenset({"ISK", "JPY", "KRW"})

#: ECB reference currencies, plus the euro itself, less those above.
SUPPORTED: frozenset[str] = frozenset(
    {
        "AUD", "BGN", "BRL", "CAD", "CHF", "CNY", "CZK", "DKK",
        "EUR", "GBP", "HKD", "HUF", "IDR", "ILS", "INR",
        "MXN", "MYR", "NOK", "NZD", "PHP", "PLN",
        "RON", "SEK", "SGD", "THB", "TRY", "USD", "ZAR",
    }
) - ZERO_DECIMAL  # fmt: skip


def is_supported(code: str) -> bool:
    return code.upper() in SUPPORTED

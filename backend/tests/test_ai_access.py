"""Ask Frankly for one account: the per-feature, per-account AI switches.

The model being reachable (`LLM_ENABLED` + key) is necessary and no longer sufficient.
A feature must also be listed in `AI_FEATURES` and the caller in `AI_ALLOWED_USERS`,
and every one of those defaults to off. The case this file exists for is the
production one: the advisor on for a single account and nothing else on for anybody.
"""

from __future__ import annotations

from collections.abc import AsyncIterator, Iterator
from typing import Any

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.config import get_settings
from app.features import AiFeature, feature_on
from app.models import User
from app.services import advisor, daily
from tests.conftest import create_account

PASSWORD = "supersecret"
ALL_OFF = {"ai_enabled": False, "nl_capture": False, "advisor": False, "ai_daily_note": False}


def _h(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


def _account(client: TestClient, db: Session, email: str) -> tuple[str, User]:
    token = create_account(client, email, PASSWORD)
    user = db.scalar(select(User).where(User.email == email))
    assert user is not None
    user.monthly_income_cents = 320_000  # so the daily note has a mood worth writing
    db.flush()
    return token, user


def _switch(monkeypatch: pytest.MonkeyPatch, *, features: str, users: str) -> None:
    monkeypatch.setenv("LLM_ENABLED", "true")
    monkeypatch.setenv("ANTHROPIC_API_KEY", "test-key-never-used")
    monkeypatch.setenv("AI_FEATURES", features)
    monkeypatch.setenv("AI_ALLOWED_USERS", users)
    get_settings.cache_clear()


@pytest.fixture
def model_calls(monkeypatch: pytest.MonkeyPatch) -> Iterator[dict[str, int]]:
    """Count calls into the model; the advisor's stream answers with a canned verdict."""
    calls = {"advisor": 0, "daily": 0, "nl": 0}

    async def stream(
        _q: str, _a: int | None, _c: dict[str, Any]
    ) -> AsyncIterator[tuple[str, dict[str, Any]]]:
        calls["advisor"] += 1
        verdict = advisor.Verdict(
            verdict="go",
            headline="You can afford it",
            evidence=[advisor.Evidence(label="Safe to spend", value="120,00 €")],
            reasoning="You have room this month.",
        )
        yield ("final", {"verdict": verdict, "input_tokens": 1, "output_tokens": 1})

    async def generate(*_args: Any, **_kwargs: Any) -> Any:
        calls["daily"] += 1
        return ("AI headline", "AI note", {})

    async def call_tool(*_args: Any, **_kwargs: Any) -> Any:
        calls["nl"] += 1
        raise AssertionError("natural-language capture must not reach the model")

    monkeypatch.setattr("app.services.advisor.stream_verdict", stream)
    monkeypatch.setattr("app.services.daily.generate", generate)
    monkeypatch.setattr("app.services.llm.call_tool", call_tool)
    yield calls
    get_settings.cache_clear()


def test_advisor_for_one_account_and_nothing_else(
    client: TestClient, db: Session, monkeypatch: pytest.MonkeyPatch, model_calls: dict[str, int]
) -> None:
    """The production configuration: Ask Frankly for one account, every other door shut."""
    mine, me = _account(client, db, "ai-me@example.com")
    theirs, _ = _account(client, db, "ai-them@example.com")
    _switch(monkeypatch, features="advisor", users=str(me.id))

    # What each client is told to render.
    assert client.get("/me/features", headers=_h(mine)).json() == {
        "ai_enabled": True,
        "nl_capture": False,
        "advisor": True,
        "ai_daily_note": False,
    }
    assert client.get("/me/features", headers=_h(theirs)).json() == ALL_OFF
    assert client.get("/features").json() == ALL_OFF, "anonymous callers are nobody"

    # The allowed account can ask, and the question is kept.
    resp = client.post("/advisor/ask", headers=_h(mine), json={"question": "240€ headphones?"})
    assert resp.status_code == 200
    assert "event: verdict" in resp.text
    assert model_calls["advisor"] == 1
    assert len(client.get("/advisor/history", headers=_h(mine)).json()) == 1

    # Anybody else is refused before the model is reached.
    resp = client.post("/advisor/ask", headers=_h(theirs), json={"question": "240€ headphones?"})
    assert resp.status_code == 503
    assert model_calls["advisor"] == 1

    # Features that were not switched on stay off even for the allowed account.
    assert (
        client.post("/nl/parse", headers=_h(mine), json={"text": "8,40 coffee"}).status_code == 503
    )
    assert model_calls["nl"] == 0


def test_advisor_on_does_not_put_the_model_on_every_home_screen(
    client: TestClient, db: Session, monkeypatch: pytest.MonkeyPatch, model_calls: dict[str, int]
) -> None:
    """The regression this design exists to prevent.

    The daily note used to ask only whether the model was reachable. Turning the model
    on for one account's advisor would have started an AI-written note — a billed call —
    on every user's home screen, the allowed account's included.
    """
    mine, me = _account(client, db, "note-me@example.com")
    theirs, _ = _account(client, db, "note-them@example.com")
    _switch(monkeypatch, features="advisor", users=str(me.id))

    for token in (mine, theirs):
        body = client.get("/advisor/daily", headers=_h(token)).json()
        assert (body["headline"], body["note"]) == daily.fallback(body["mood"])
    assert model_calls["daily"] == 0


def test_the_daily_note_follows_the_allow_list_too(
    client: TestClient, db: Session, monkeypatch: pytest.MonkeyPatch, model_calls: dict[str, int]
) -> None:
    mine, me = _account(client, db, "note2-me@example.com")
    theirs, _ = _account(client, db, "note2-them@example.com")
    _switch(monkeypatch, features="advisor,ai_daily_note", users=str(me.id))

    assert client.get("/advisor/daily", headers=_h(mine)).json()["headline"] == "AI headline"
    assert model_calls["daily"] == 1
    body = client.get("/advisor/daily", headers=_h(theirs)).json()
    assert (body["headline"], body["note"]) == daily.fallback(body["mood"])
    assert model_calls["daily"] == 1


@pytest.mark.parametrize(
    ("features", "users"),
    [
        ("", "*"),  # no feature listed
        ("*", ""),  # nobody allowed
        (" , ", "*"),  # blank entries are nothing, not everything
        ("advisor", " , "),
        ("nl_capture,ai_daily_note", "*"),  # some features, not this one
    ],
)
def test_every_switch_fails_closed(
    client: TestClient,
    db: Session,
    monkeypatch: pytest.MonkeyPatch,
    model_calls: dict[str, int],
    features: str,
    users: str,
) -> None:
    token, _ = _account(client, db, "closed@example.com")
    _switch(monkeypatch, features=features, users=users)
    assert client.get("/me/features", headers=_h(token)).json()["advisor"] is False
    resp = client.post("/advisor/ask", headers=_h(token), json={"question": "hi"})
    assert resp.status_code == 503
    assert model_calls["advisor"] == 0


def test_no_key_means_nothing_whatever_the_lists_say(
    client: TestClient, db: Session, monkeypatch: pytest.MonkeyPatch, model_calls: dict[str, int]
) -> None:
    token, me = _account(client, db, "nokey@example.com")
    _switch(monkeypatch, features="*", users="*")
    monkeypatch.setenv("ANTHROPIC_API_KEY", "  ")
    get_settings.cache_clear()
    assert client.get("/me/features", headers=_h(token)).json() == ALL_OFF
    assert feature_on(AiFeature.ADVISOR, me) is False


def test_the_allow_list_reads_ids_loosely_but_matches_exactly(
    client: TestClient, db: Session, monkeypatch: pytest.MonkeyPatch, model_calls: dict[str, int]
) -> None:
    """Spaces and capitals as pasted into a dashboard are fine; a near-miss is not."""
    _, me = _account(client, db, "listed@example.com")
    _switch(monkeypatch, features=" Advisor ", users=f" {str(me.id).upper()} , someone-else")
    assert feature_on(AiFeature.ADVISOR, me) is True
    _switch(monkeypatch, features="advisor", users=str(me.id)[:-1])
    assert feature_on(AiFeature.ADVISOR, me) is False


def test_an_anonymous_caller_is_still_a_401_first(
    client: TestClient, monkeypatch: pytest.MonkeyPatch, model_calls: dict[str, int]
) -> None:
    _switch(monkeypatch, features="advisor", users="*")
    assert client.post("/advisor/ask", json={"question": "hi"}).status_code == 401
    assert client.get("/me/features").status_code == 401

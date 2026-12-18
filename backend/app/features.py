"""Feature gating for the model-backed features — the only ones that cost API usage.

Three features call Anthropic and therefore bill: natural-language capture (§7b),
the Advisor (§7c) and Frankly's AI-written daily note. A feature is on for a user only
when all three of these hold, and each defaults to off:

  * the model is reachable: ``LLM_ENABLED=true`` plus a real ``ANTHROPIC_API_KEY``;
  * the feature is switched on: listed in ``AI_FEATURES`` (or ``*``);
  * the user is allowed: their id is listed in ``AI_ALLOWED_USERS`` (or ``*``).

Three switches rather than one because "on" used to mean on for every feature and
every account. Enabling the advisor for a single account would then have started the
AI daily note for *everyone* — a model call on every user's home screen — which is
the opposite of what was asked for and would bill silently.

The gate is enforced at three depths so nothing can quietly bill:
  * ``GET /me/features`` tells the client what to render (presentation only);
  * ``Depends`` guards reject the routed calls with 503 before any model call;
  * ``llm.get_client()`` refuses to build an Anthropic client at all while the model
    is unreachable, which catches any future code path that forgets the route guard.
"""

from __future__ import annotations

from collections.abc import Callable
from enum import StrEnum
from typing import Annotated

from fastapi import Depends, HTTPException, status

from app.config import get_settings
from app.deps import CurrentUser
from app.models import User


class AiFeature(StrEnum):
    """The billable features, keyed the same way ``GET /features`` reports them."""

    NL_CAPTURE = "nl_capture"
    ADVISOR = "advisor"
    DAILY_NOTE = "ai_daily_note"


LABELS: dict[AiFeature, str] = {
    AiFeature.NL_CAPTURE: "Natural-language capture",
    AiFeature.ADVISOR: "Ask Frankly",
    AiFeature.DAILY_NOTE: "Frankly's daily note",
}


class AiDisabledError(RuntimeError):
    """A service tried to reach the model while the AI features are switched off."""


def ai_enabled() -> bool:
    """True when the model can be reached at all: the flag is on *and* a key is set.

    Necessary, not sufficient — whether a given feature is on for a given user is
    `feature_on`. Read at call time (not import time) so the flag can be flipped
    without a rebuild, and so tests can toggle it via the settings cache.
    """
    settings = get_settings()
    return settings.llm_enabled and bool(settings.anthropic_api_key.strip())


def _listed(raw: str) -> tuple[bool, frozenset[str]]:
    """(everyone, names) from a comma-separated setting. Blank means nobody."""
    items = frozenset(part.strip().lower() for part in raw.split(",") if part.strip())
    return "*" in items, items


def feature_on(feature: AiFeature, user: User | None) -> bool:
    """Whether `feature` is on for `user` — model reachable, feature listed, user allowed.

    With no user (an anonymous caller) only an allow-list of `*` can say yes. Fails
    closed on every axis: an unset or blank setting switches nothing on.
    """
    if not ai_enabled():
        return False
    settings = get_settings()
    all_features, features = _listed(settings.ai_features)
    if not (all_features or feature.value in features):
        return False
    everyone, users = _listed(settings.ai_allowed_users)
    return everyone or (user is not None and str(user.id).lower() in users)


def coming_soon_detail(feature: AiFeature) -> str:
    return (
        f"{LABELS[feature]} is coming soon — Frankly's AI features are switched off "
        "in this build. Everything else works as normal."
    )


def require_ai(feature: AiFeature) -> Callable[[User], None]:
    """Build a dependency that 503s a billable route unless it is on for this user.

    It takes the signed-in user itself, so an anonymous call is still a 401 before it
    is ever a 503 (FastAPI resolves the shared `CurrentUser` once per request).
    """

    def guard(user: CurrentUser) -> None:
        if not feature_on(feature, user):
            raise HTTPException(status.HTTP_503_SERVICE_UNAVAILABLE, coming_soon_detail(feature))

    return guard


# Declare these *after* `CurrentUser` in a signature so auth still answers first.
NlCaptureGate = Annotated[None, Depends(require_ai(AiFeature.NL_CAPTURE))]
AdvisorGate = Annotated[None, Depends(require_ai(AiFeature.ADVISOR))]

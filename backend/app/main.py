import logging

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from slowapi.errors import RateLimitExceeded

from app.config import get_settings
from app.deps import CurrentUser
from app.features import AiFeature, feature_on
from app.limits import limiter, rate_limit_handler
from app.models import User
from app.routers import (
    accounts,
    advisor,
    assets,
    auth,
    budgets,
    categories,
    data,
    goals,
    insights,
    nl,
    notifications,
    oauth,
    recurring,
    transactions,
)
from app.schemas import FeaturesOut


def _configure_logging() -> None:
    """Emit the app's structured JSON logs (e.g. per-call LLM usage, §7a/§12) to stdout.

    Scoped to the ``frankly`` logger with ``propagate=False`` so it doesn't disturb
    uvicorn's own loggers.
    """
    logger = logging.getLogger("frankly")
    if not logger.handlers:
        handler = logging.StreamHandler()
        handler.setFormatter(logging.Formatter("%(message)s"))
        logger.addHandler(handler)
        logger.setLevel(logging.INFO)
        logger.propagate = False


def create_app() -> FastAPI:
    _configure_logging()
    settings = get_settings()
    app = FastAPI(title="Frankly API", version="0.1.0")

    # Toggled per-environment rather than at import, so the test suite (which
    # registers many accounts a minute) can switch it off.
    limiter.enabled = settings.rate_limit_enabled
    limiter.reset()
    app.state.limiter = limiter
    app.add_exception_handler(RateLimitExceeded, rate_limit_handler)

    app.add_middleware(
        CORSMiddleware,
        allow_origins=settings.cors_origins,
        allow_credentials=True,
        allow_methods=["*"],
        allow_headers=["*"],
    )

    @app.get("/healthz")
    def healthz() -> dict[str, str]:
        return {"status": "ok"}

    def _features_for(user: User | None) -> FeaturesOut:
        nl = feature_on(AiFeature.NL_CAPTURE, user)
        ask = feature_on(AiFeature.ADVISOR, user)
        note = feature_on(AiFeature.DAILY_NOTE, user)
        return FeaturesOut(
            ai_enabled=nl or ask or note, nl_capture=nl, advisor=ask, ai_daily_note=note
        )

    @app.get("/features", response_model=FeaturesOut)
    def features() -> FeaturesOut:
        """What is on for *anyone*: true only for a feature switched on for everybody.

        Unauthenticated, so it reveals nothing user-specific. Signed-in clients read
        `/me/features`, which answers for the caller.
        """
        return _features_for(None)

    @app.get("/me/features", response_model=FeaturesOut)
    def my_features(user: CurrentUser) -> FeaturesOut:
        """What is on for the signed-in caller — the only answer a client should render.

        The same `feature_on` the route guards use, so a feature shown here is one the
        guard will let through, and one hidden here is one it will refuse.
        """
        return _features_for(user)

    app.include_router(auth.router)
    app.include_router(oauth.router)
    app.include_router(categories.router)
    app.include_router(accounts.router)
    app.include_router(assets.router)
    app.include_router(transactions.router)
    app.include_router(budgets.router)
    app.include_router(goals.router)
    app.include_router(insights.router)
    app.include_router(recurring.router)
    app.include_router(nl.router)
    app.include_router(advisor.router)
    app.include_router(notifications.router)
    app.include_router(data.router)
    return app


app = create_app()

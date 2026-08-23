"""Taking your data out, and taking your account off.

Both are the same idea from opposite ends: this app holds somebody's whole financial
history, and holding it is only defensible if leaving is as easy as arriving.

The export exists because the only one before it was a month of transactions as a CSV —
a report, not your data. It could not rebuild a ledger, and it said nothing about what
else was on file.
"""

from __future__ import annotations

import datetime as dt
import json
import logging

from fastapi import APIRouter, HTTPException, Response, status

from app.deps import CurrentUser, DbSession
from app.schemas import DeleteAccountIn
from app.services import export

log = logging.getLogger("frankly")

router = APIRouter(tags=["data"])


@router.get("/export")
def export_everything(user: CurrentUser, db: DbSession) -> Response:
    """Every row this app holds about you, as one JSON file.

    Returned as a download rather than as an API body: this is a thing to keep, and a
    browser that renders forty thousand lines of JSON in a tab has not given anybody
    their data.

    Not paginated, deliberately, unlike every other list here. A partial export is the
    same lie the truncated CSV told — it looks complete and is not. A personal ledger is
    small enough that the whole thing fits in one response; if that ever stops being true
    the answer is streaming, not a page.
    """
    document = export.build(db, user, exported_at=dt.datetime.now(dt.UTC))
    stamp = dt.datetime.now(dt.UTC).strftime("%Y-%m-%d")
    log.info('{"event":"export","user_id":"%s"}', user.id)
    return Response(
        content=json.dumps(document, indent=2, ensure_ascii=False),
        media_type="application/json",
        headers={"Content-Disposition": f'attachment; filename="frankly-{stamp}.json"'},
    )


@router.delete("/me", status_code=status.HTTP_204_NO_CONTENT)
def delete_account(
    body: DeleteAccountIn, user: CurrentUser, db: DbSession, response: Response
) -> None:
    """Delete the account and everything in it. There is no undo and no grace period.

    **Confirmed by typing the email address**, not the password. A password would lock
    out everyone who signed in with Google — they have none — and the point of the
    confirmation is not proving identity (the bearer token already did that) but making
    the action deliberate. Typing your own address is hard to do by accident and possible
    for everybody.

    Every user-owned table cascades from `users`, including the credentials this deletes
    along with the data: sessions, OTP codes, and the Google link. Postgres resolves the
    ordering itself despite `transactions.account_id` being RESTRICT, which
    `test_data_ownership` pins — if the foreign-key graph ever changes so that it cannot,
    that test fails rather than production doing so.

    The refresh cookie is cleared on the way out. Leaving it would send a token for a
    user who no longer exists on every subsequent request.
    """
    if body.email.strip().lower() != user.email.strip().lower():
        raise HTTPException(
            status.HTTP_400_BAD_REQUEST,
            "That doesn't match the email on this account, so nothing was deleted.",
        )

    user_id = user.id
    db.delete(user)
    db.commit()
    # Imported here rather than at module scope: `_clear_refresh_cookie` reads settings at
    # call time and lives in the auth router, and importing that at module scope would
    # make this module's import order matter.
    from app.routers.auth import _clear_refresh_cookie

    _clear_refresh_cookie(response)
    log.info('{"event":"account_deleted","user_id":"%s"}', user_id)

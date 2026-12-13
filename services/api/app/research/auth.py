"""Use Supabase Auth for mobile sessions. Never accept client-supplied roles."""
from dataclasses import dataclass
from uuid import UUID

import httpx
from fastapi import Depends, HTTPException
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer

from app.config import settings
from app.research.store import base_url, supabase_headers


@dataclass(frozen=True)
class Member:
    id: str
    admin: bool
    token: str


async def as_member(token, path, params=None):
    if not settings.supabase_key:
        raise HTTPException(503, "Configure the Supabase publishable key.")
    try:
        async with httpx.AsyncClient(timeout=12) as client:
            result = await client.get(base_url() + path, params=params,
                                      headers=supabase_headers(settings.supabase_key, token))
            if result.status_code in (400, 401, 403):
                raise HTTPException(401, "Sign in again.")
            result.raise_for_status()
            return result.json()
    except (httpx.HTTPError, ValueError) as exc:
        raise HTTPException(503, "Supabase is unavailable.") from exc


async def member(auth: HTTPAuthorizationCredentials = Depends(HTTPBearer())):
    user = await as_member(auth.credentials, "/auth/v1/user")
    emails = {v.strip().casefold() for v in settings.research_admin_emails.split(",") if v.strip()}
    try:
        uid = str(UUID(user["id"]))
    except (KeyError, ValueError, TypeError) as exc:
        raise HTTPException(401, "Invalid account.") from exc
    email = (user.get("email") or "").casefold()
    return Member(uid, bool(user.get("email_confirmed_at") and email in emails), auth.credentials)


async def editor(user: Member = Depends(member)):
    if not user.admin:
        raise HTTPException(403, "Research editor access is required.")
    return user


async def owned_trip(user, trip_id):
    rows = await as_member(user.token, "/rest/v1/saved_trips", {
        "select": "destination_name,guide_json", "user_id": "eq." + user.id, "id": "eq." + str(trip_id)
    })
    if not rows:
        raise HTTPException(404, "Saved trip not found.")
    return rows[0]

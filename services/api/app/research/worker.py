"""Durable queue. Each section is checkpointed before requesting the next."""
import argparse
import asyncio
import copy
import logging
import unicodedata
from datetime import date, datetime, timedelta, timezone
from uuid import uuid4

from fastapi import HTTPException

from app.config import settings
from app.research.discovery import FIELDS, SearchError, discover
from app.research.editorial import check_claims, collect, expiry, key
from app.research.sources import Pages, authority, normalized
from app.research.store import OPEN, PUBLICATIONS, RUNS, get_store

log = logging.getLogger(__name__)


def slugify(destination):
    # A syllable may include several vowel signs. Dropping combining marks
    # collapses distinct names in Hindi and other Indian languages.
    text = unicodedata.normalize("NFC", destination.strip().casefold())
    letters = "".join(c if c.isalnum() or unicodedata.category(c).startswith("M")
                      else " " for c in text)
    slug = "-".join(letters.split())
    if not slug:
        raise ValueError("Enter a destination name.")
    return slug


def new_run(destination, languages, actor, *, previous=None, sections=None, focus=""):
    claims = []
    if previous:
        claims = copy.deepcopy([c for c in previous["data"]["claims"] if c["decision"] == "approved"])
    return {"id": str(uuid4()), "slug": slugify(destination), "destination": destination,
            "status": "queued", "data": {
                "requested_by": actor, "languages": languages, "focus": focus,
                "previous": previous["id"] if previous else None,
                "sections": {s: "queued" for s in (sections or FIELDS)},
                "claims": claims, "errors": {}, "usage": {},
            }}


def merge(claims, additions):
    for addition in additions:
        old = next((c for c in claims if key(c) == key(addition)
                    and normalized(c["value"]) == normalized(addition["value"])), None)
        if old:
            if old["eligible"] and not addition["eligible"]:
                continue
            claims.remove(old)
        claims.append(addition)
    check_claims(claims)


async def recheck(claims, pages):
    due = (date.today() + timedelta(days=2)).isoformat()
    for claim in claims:
        if claim["expires_on"] > due:
            continue
        claim["decision"] = "pending"
        claim.pop("review", None)
        for source in claim["evidence"]:
            body = await pages.read(source["url"])
            source["matched"] = normalized(source["excerpt"]) in body
            source["official"] = authority(source["url"])
        claim["checked_on"] = date.today().isoformat()
        claim["expires_on"] = expiry(claim["field"])
    check_claims(claims)


async def queue_refreshes(store):
    """Recheck due sources without any paid discovery or automatic publishing."""
    due = (date.today() + timedelta(days=2)).isoformat()
    for publication in await store.list(PUBLICATIONS, manifest=True):
        if publication["expires_on"] > due:
            continue
        rows = await store.list(RUNS, filters={"slug": publication["slug"]})
        if any(r["status"] in OPEN for r in rows):
            continue
        previous = await store.get(RUNS, publication["run_id"])
        try:
            await store.insert(RUNS, new_run(previous["destination"], previous["data"]["languages"],
                                              "refresh", previous=previous, sections=["recheck"]))
        except HTTPException as exc:
            if exc.status_code != 409:
                raise


async def process_run(store, run):
    # Optimistic lease. A crashed request is flagged, never silently re-billed.
    run["status"] = "running"
    try:
        run = await store.save(RUNS, run)
    except HTTPException as exc:
        if exc.status_code == 409:
            return
        raise
    pages = Pages()
    for section in list(run["data"]["sections"]):
        data = run["data"]
        state = data["sections"][section]
        if state == "running":
            data["sections"][section] = "error"
            data["errors"][section] = "Interrupted. Review before requesting another search."
            continue
        if state != "queued":
            continue
        data["sections"][section] = "running"
        run = await store.save(RUNS, run)
        data = run["data"]
        try:
            if section == "recheck":
                await recheck(data["claims"], pages)
            else:
                bucket = "research-local" if settings.ai_provider == "ollama" else "research"
                if not await store.reserve(bucket, settings.research_daily_limit):
                    raise SearchError("Daily research budget reached. Try again tomorrow.")
                result = await discover(run["destination"], data["languages"], section,
                                        focus=data["focus"], pages=pages)
                data["usage"][section] = {**result.usage, "skipped": result.skipped, "sources": len(result.sources)}
                if not result.findings:
                    raise SearchError("No usable findings returned.")
                merge(data["claims"], await collect(result, section, run["destination"], pages))
            data["sections"][section] = "done"
        except SearchError as exc:
            data["sections"][section] = "error"
            data["errors"][section] = str(exc)
            if any(word in str(exc) for word in ("quota", "rate limit", "budget", "HTTP 401",
                                                 "Configure", "Ollama", "cloud alias")):
                for pending, status in data["sections"].items():
                    if status == "queued":
                        data["sections"][pending] = "error"
                        data["errors"][pending] = "Skipped after a provider or usage limit error."
        except Exception as exc:
            log.warning("Research section %s failed (%s)", section, type(exc).__name__)
            data["sections"][section] = "error"
            data["errors"][section] = "Could not process this section. Retry or enter evidence manually."
        run = await store.save(RUNS, run)
    run["status"] = "review" if run["data"]["claims"] else "failed"
    await store.save(RUNS, run)


async def tick(store, *, refresh=False):
    if refresh:
        await queue_refreshes(store)
    stale = datetime.now(timezone.utc) - timedelta(minutes=30)
    abandoned = [r for r in await store.list(RUNS, filters={"status": "running"})
                 if datetime.fromisoformat(r["updated_at"]) < stale]
    pending = abandoned + await store.list(RUNS, filters={"status": "queued"})
    if pending:
        await process_run(store, min(pending, key=lambda r: r["created_at"]))
    return bool(pending)


async def work(once):
    last_refresh = None
    while True:
        try:
            refresh = settings.research_auto_refresh and last_refresh != date.today()
            busy = await tick(get_store(), refresh=refresh)
            if refresh:
                last_refresh = date.today()
            if once:
                return
            if not busy:
                await asyncio.sleep(15)
        except HTTPException as exc:
            if once:
                raise
            log.warning("Research store unavailable (%s)", exc.status_code)
            await asyncio.sleep(30)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--once", action="store_true", help="Process at most one queued job and exit")
    asyncio.run(work(parser.parse_args().once))

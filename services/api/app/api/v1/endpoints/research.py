from collections import defaultdict
from datetime import date
from typing import Literal
from uuid import UUID, uuid4

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, ConfigDict, Field

from app.config import settings

from app.research.auth import Member, editor, member, owned_trip
from app.research.discovery import FIELDS, Finding, SearchResult
from app.research.editorial import build_publication, collect, decide, summary
from app.research.planning import respond
from app.research.sources import Pages, canonical, normalized
from app.research.store import PUBLICATIONS, REPORTS, RUNS, conflict, get_store
from app.research.worker import merge, new_run, slugify

router = APIRouter()
router.add_api_route("/responses", respond, methods=["POST"])


class Body(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)


class Start(Body):
    destination: str = Field(min_length=2, max_length=100, pattern=r"^[\p{L}\p{M}\p{N} .,'()-]+$")
    languages: str = Field(default="English, Hindi", min_length=2, max_length=100, pattern=r"^[\p{L}\p{M} ,\-]+$")


class Revision(Body):
    version: int = Field(gt=0)


class Decision(Revision):
    ids: list[UUID] = Field(min_length=1, max_length=250)
    decision: Literal["approved", "rejected", "pending"]
    note: str = Field(default="", max_length=500)


class Repeat(Revision):
    section: str
    focus: str = Field(default="", max_length=300)


class Correction(Revision):
    section: str
    finding: Finding
    replaces: UUID | None = None


class Report(Body):
    trip_id: UUID
    subject: str = Field(min_length=1, max_length=160)
    topic: Literal["wait", "diet", "fare", "closure", "tip"]
    answer: str = Field(min_length=1, max_length=400)


class Moderate(Revision):
    decision: Literal["accepted", "rejected"]


async def current(store, run_id, revision, allowed=("review",)):
    row = await store.get(RUNS, str(run_id))
    if revision.version != row["version"] or row["status"] not in allowed:
        conflict()
    return row


@router.get("/me")
async def me(user: Member = Depends(member)):
    if not user.admin:
        return {"editor": False}
    return {"editor": True, "provider": settings.ai_provider,
            "storage": "local" if settings.research_local_db else "supabase",
            "places": settings.research_check_places and bool(settings.google_maps_api_key)}


@router.get("/catalog")
async def catalog(store=Depends(get_store)):
    return [r for r in await store.list(PUBLICATIONS, manifest=True) if r["expires_on"] > date.today().isoformat()]


@router.get("/catalog/{slug}")
async def guide(slug: str, store=Depends(get_store)):
    if not slug or len(slug) > 200 or not slug[0].isalpha() or slugify(slug) != slug:
        raise HTTPException(404)
    row = await store.get(PUBLICATIONS, slug)
    if row["expires_on"] <= date.today().isoformat():
        raise HTTPException(410, "This guide needs re-verification.")
    return row


@router.post("/runs", status_code=201)
async def start(body: Start, user: Member = Depends(editor), store=Depends(get_store)):
    destination = ", ".join(part.strip() for part in body.destination.split(",") if part.strip())
    if (len(destination) < 2 or not destination[0].isalpha()
            or len(destination.split(",")) > 2):
        raise HTTPException(422, "Use a city name and optional state.")
    slug = slugify(destination)
    previous = next((r for r in await store.list(RUNS, filters={"slug": slug})
                     if r["status"] == "published"), None)
    return summary(await store.insert(RUNS, new_run(destination, body.languages, user.id, previous=previous)))


@router.get("/runs")
async def runs(user: Member = Depends(editor), store=Depends(get_store)):
    return [summary(row) for row in await store.list(RUNS)]


@router.get("/runs/{run_id}")
async def details(run_id: UUID, user: Member = Depends(editor), store=Depends(get_store)):
    row = await store.get(RUNS, str(run_id))
    return {**summary(row), **row["data"]}


@router.post("/runs/{run_id}/review")
async def review(run_id: UUID, body: Decision, user: Member = Depends(editor), store=Depends(get_store)):
    row = await current(store, run_id, body)
    try:
        decide(row["data"]["claims"], {str(uid) for uid in body.ids}, body.decision, user.id, body.note)
    except ValueError as exc:
        raise HTTPException(422, str(exc)) from exc
    return summary(await store.save(RUNS, row))


@router.post("/runs/{run_id}/correct")
async def correct(run_id: UUID, body: Correction, user: Member = Depends(editor), store=Depends(get_store)):
    row = await current(store, run_id, body, ("review", "failed"))
    item = body.finding
    if item.field not in FIELDS.get(body.section, ()):
        raise HTTPException(422, "Unsupported research field.")
    result = SearchResult([item], {canonical(s.url) for s in item.evidence}, {})
    additions = await collect(result, body.section, row["destination"], Pages(), manual=True)
    if not any(e["matched"] for e in additions[0]["evidence"]):
        raise HTTPException(422, "Could not match the exact excerpt on a public HTTPS page.")
    claims = row["data"]["claims"]
    if body.replaces:
        try:
            decide(claims, {str(body.replaces)}, "rejected", user.id, "Replaced with new evidence")
        except ValueError as exc:
            raise HTTPException(422, str(exc)) from exc
    additions[0]["submitted_by"] = user.id
    merge(claims, additions)
    row["status"] = "review"
    return summary(await store.save(RUNS, row))


@router.post("/runs/{run_id}/retry")
async def retry(run_id: UUID, body: Repeat, user: Member = Depends(editor), store=Depends(get_store)):
    row = await current(store, run_id, body, ("review", "failed"))
    if body.section not in (*FIELDS, "recheck"):
        raise HTTPException(422, "Choose a valid research section.")
    data = row["data"]
    data["focus"] = body.focus
    data["sections"][body.section] = "queued"
    data["errors"].pop(body.section, None)
    row["status"] = "queued"
    return summary(await store.save(RUNS, row))


@router.post("/runs/{run_id}/discard")
async def discard(run_id: UUID, body: Revision, user: Member = Depends(editor), store=Depends(get_store)):
    row = await current(store, run_id, body, ("queued", "failed", "review"))
    row["status"] = "discarded"
    row["data"]["discarded_by"] = user.id
    return summary(await store.save(RUNS, row))


def preview_document(row):
    try:
        return build_publication(row)
    except ValueError as exc:
        raise HTTPException(422, str(exc)) from exc


@router.post("/runs/{run_id}/preview")
async def preview(run_id: UUID, body: Revision, user: Member = Depends(editor), store=Depends(get_store)):
    return preview_document(await current(store, run_id, body))


@router.post("/runs/{run_id}/publish")
async def publish(run_id: UUID, body: Revision, user: Member = Depends(editor), store=Depends(get_store)):
    row = await current(store, run_id, body)
    publication = preview_document(row)
    await store.publish(row, publication, user.id)
    return {"slug": row["slug"], "status": "published"}


@router.post("/reports", status_code=201)
async def report(body: Report, user: Member = Depends(member), store=Depends(get_store)):
    trip = await owned_trip(user, body.trip_id)
    subjects = {trip["destination_name"]}
    for day in trip["guide_json"].get("itineraryDays", []):
        subjects.update(stop.get("title") for stop in day.get("stops", []))
    if body.subject not in subjects:
        raise HTTPException(422, "Select a stop from your trip.")
    if not await store.reserve("report:" + user.id, 20):
        raise HTTPException(429, "Daily report limit reached.")
    await store.insert(REPORTS, {**body.model_dump(mode="json"), "id": str(uuid4()), "user_id": user.id,
                                 "destination": trip["destination_name"], "status": "pending"})
    return {"status": "pending"}


@router.get("/reports")
async def reports(user: Member = Depends(editor), store=Depends(get_store)):
    pending, grouped = [], defaultdict(set)
    for row in await store.list(REPORTS):
        if row["status"] == "pending":
            pending.append({k: row[k] for k in ("id", "version", "destination", "subject", "topic", "answer", "created_at")})
        if row["status"] == "accepted":
            keys = tuple(normalized(row[k]) for k in ("destination", "subject", "topic", "answer"))
            grouped[keys].add(row["user_id"])
    # Never promote reports directly to facts, even when several people agree.
    signals = [{"destination": k[0], "subject": k[1], "topic": k[2], "answer": k[3], "travellers": len(v)}
               for k, v in grouped.items() if len(v) >= 2]
    return {"pending": pending, "signals": signals}


@router.post("/reports/{report_id}")
async def moderate(report_id: UUID, body: Moderate, user: Member = Depends(editor), store=Depends(get_store)):
    row = await store.get(REPORTS, str(report_id))
    if row["version"] != body.version or row["status"] != "pending":
        conflict()
    await store.save(REPORTS, {**row, "status": body.decision, "reviewer": user.id})
    return {"status": body.decision}

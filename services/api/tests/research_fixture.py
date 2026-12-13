"""Deterministic loopback-only manual QA environment. No external APIs or credentials."""
import asyncio
import tempfile
from contextlib import asynccontextmanager, suppress
from pathlib import Path

import uvicorn
from fastapi import FastAPI
from fastapi.responses import FileResponse
from fastapi.staticfiles import StaticFiles
from starlette.middleware.trustedhost import TrustedHostMiddleware

from app.api.v1.endpoints import research
from app.config import settings
from app.research import worker
from app.research.discovery import Finding, SearchResult
from app.research.sources import Pages
from app.research.store import LocalStore, get_store, now

USER_ID = "00000000-0000-4000-8000-000000000001"
TRIP_ID = "00000000-0000-4000-8000-000000000002"
USER = {"id": USER_ID, "aud": "authenticated", "role": "authenticated",
        "email": "editor@example.test", "email_confirmed_at": now(),
        "created_at": now(), "app_metadata": {}, "user_metadata": {"first_name": "Riya"}}
TRIP = {"id": TRIP_ID, "user_id": USER_ID, "destination_name": "Jaipur",
        "destination_address": "Rajasthan, India", "guide_id": "example", "created_at": now(),
        "updated_at": now(), "guide_json": {
            "destinationName": "Jaipur", "intake": {"sourceId": "jaipur", "destination": "Jaipur"},
            "itineraryDays": [{"dayNumber": 1, "title": "Old city", "stops": [
                {"title": "City Palace", "time": "10:00 AM", "type": "attraction"},
                {"title": "Lunch", "time": "1:00 PM", "type": "restaurant"}]}]}}
SITE = "https://www.tourism.rajasthan.gov.in/city-palace.html"
QUOTE = "City Palace is a palace complex in the walled city."
MENU = "Example Kitchen serves lunch and offers Jain meals on request."
FARE = "City Palace entry for adults is 100 or 200 with a guided tour."


async def fixture_search(destination, languages, section, **kwargs):
    # Keep the emulator path short. All synthetic examples stay in this process.
    rows = [Finding(subject="City Palace", field="why_worth_it",
                    value="A palace complex in the walled city.",
                    evidence=[{"url": SITE, "excerpt": QUOTE}])] if section == "attractions" else []
    return SearchResult(rows, {SITE}, {"web_calls": 0})


async def fixture_read(self, url):
    return " ".join((QUOTE, MENU, FARE)).casefold() if url == SITE else ""


async def loop(store):
    while True:
        await worker.tick(store)
        await asyncio.sleep(0.5)


@asynccontextmanager
async def lifespan(app):
    settings.supabase_url = "http://127.0.0.1:8199"
    settings.supabase_key = "local-fixture"
    settings.supabase_service_role_key = None
    settings.openai_api_key = None
    settings.research_check_places = False
    settings.research_admin_emails = USER["email"]
    worker.discover = fixture_search
    Pages.read = fixture_read
    with tempfile.TemporaryDirectory() as folder:
        store = LocalStore(Path(folder) / "qa.sqlite3")
        app.dependency_overrides[get_store] = lambda: store
        task = asyncio.create_task(loop(store))
        try:
            yield
        finally:
            task.cancel()
            with suppress(asyncio.CancelledError):
                await task


app = FastAPI(lifespan=lifespan)
app.add_middleware(TrustedHostMiddleware, allowed_hosts=["127.0.0.1", "localhost"])
app.include_router(research.router, prefix="/api/v1/research")


@app.post("/auth/v1/token")
async def token():
    return {"access_token": "fixture-session", "token_type": "bearer", "expires_in": 7200,
            "refresh_token": "fixture-refresh", "user": USER}


@app.get("/auth/v1/user")
async def user():
    return USER


@app.get("/rest/v1/saved_trips")
async def trips():
    return [TRIP]


@app.get("/rest/v1/trip_checklists")
async def lists():
    return []


@app.get("/phone")
async def phone():
    return FileResponse(Path(__file__).with_name("phone.html"))


# Optional Flutter web build of the same debug target as the emulator.
# Serve only the dedicated preview directory, never the app source or .env.
WEB_PREVIEW = Path(__file__).resolve().parents[3] / "apps/mobile/build/qa-web"
if (WEB_PREVIEW / "index.html").is_file():
    app.mount("/", StaticFiles(directory=WEB_PREVIEW, html=True))


if __name__ == "__main__":
    uvicorn.run(app, host="127.0.0.1", port=8199, access_log=False, proxy_headers=False)

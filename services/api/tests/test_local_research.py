import json
from datetime import date, timedelta
from uuid import uuid4

import httpx
import pytest
from fastapi import HTTPException

from app.config import settings
from app.research import discovery, local_search, worker
from app.research.auth import Member
from app.research.editorial import check_claims, decide
from app.research.local_model import LocalError, generate, local_url
from app.research.local_search import Passage, extract, passages
from app.research.planning import PlanningTask, respond
from app.research.sources import Pages
from app.research.store import LocalStore, get_store
from app.research.studio import create_studio
from app.services.ai_service import AIService
from tests.research_fixture import SITE


@pytest.fixture
def local(tmp_path, monkeypatch):
    monkeypatch.setattr(settings, "ai_provider", "ollama")
    monkeypatch.setattr(settings, "app_env", "test")
    monkeypatch.setattr(settings, "ollama_url", "http://127.0.0.1:11434")
    monkeypatch.setattr(settings, "ollama_model", "gemma3:4b")
    monkeypatch.setattr(settings, "research_local_db", str(tmp_path / "local.sqlite3"))
    monkeypatch.setattr(settings, "research_check_places", False)
    monkeypatch.setattr(settings, "openai_api_key", "must-not-be-used")
    get_store.cache_clear()
    yield get_store()
    get_store.cache_clear()


def example(subject="City Palace", field="why_worth_it", value="Royal palace in the walled city",
            excerpt="City Palace is a royal palace in the walled city.", section="attractions"):
    return {"id": str(uuid4()), "subject": subject, "field": field, "value": value, "section": section,
            "evidence": [{"matched": True, "official": True, "url": SITE, "excerpt": excerpt}],
            "decision": "pending", "expires_on": (date.today() + timedelta(days=1)).isoformat(), "places": {}}


@pytest.mark.parametrize("claim", [
    example("Hawa Mahal", excerpt="A royal palace in the walled city is beside Nahargarh Fort."),
    example("Moti Dungri Fort", "coordinates", "26.99,75.88", "Moti Dungri Fort 26.98 75.89"),
    example(field="entry_fee", value="50", excerpt="City Palace entry costs INR 150"),
    example(field="entry_fee", value="₹101", excerpt="City Palace entry costs INR 100"),
    example(field="why_worth_it", value="Free music concerts and local dancing"),
    example("Corner Cafe", "halal", "certified", "Corner Cafe has halal chicken.", "restaurants"),
    example("Corner Cafe", "halal", "restaurant_confirmed", "Corner Cafe is not halal.", "restaurants"),
    example("Corner Cafe", "jain_available", "restaurant_confirmed", "Corner Cafe is pure veg.", "restaurants"),
    example("Corner Cafe", "veg_only", "restaurant_confirmed", "Corner Cafe has vegetarian options.", "restaurants"),
    example("Metro Rail", "airport", "Metro Rail", "Metro Rail is in Jaipur", "transport"),
    example("City buses", "transport_reality_check", "City buses have fares of 20",
            "City buses have fares of 20", "transport"),
])
def test_matching_a_real_quote_does_not_establish_the_claim(claim):
    check_claims([claim])
    assert not claim["eligible"] and not claim["batchable"] and claim["reason"]
    with pytest.raises(ValueError):
        decide([claim], {claim["id"]}, "approved", "editor", "checked")


def test_only_supporting_urls_count_toward_grade():
    item = example()
    item["evidence"][0].update(official=False, url="https://another.example/")
    item["evidence"].append({"matched": True, "official": True, "url": SITE,
                             "excerpt": "Famous museum in Jaipur"})
    check_claims([item])
    assert item["eligible"] and item["grade"] == "community"
    assert not item["batchable"]
    assert not item["evidence"][1]["supports"]
    assert worker.slugify("काशी") != worker.slugify("कुशी")


def test_citations_come_from_server_not_model_text():
    sample = [Passage(SITE, "City Palace is a royal palace in the walled city.")]
    good = {"subject": "City Palace", "field": "why_worth_it", "value": "Royal palace", "references": [1]}
    data = json.dumps({"findings": [good, {**good, "references": [0]}, {**good, "references": [2]},
                                    {**good, "references": [True]}, {**good, "references": [-1]},
                                    {**good, "references": ["https://invented.example"]}]})
    rows, skipped = extract(data, "attractions", sample, 12)
    assert skipped == 5 and len(rows) == 1
    assert rows[0].evidence[0].url == SITE and rows[0].evidence[0].excerpt == sample[0].text
    assert not passages({SITE: "Privacy policy of the Palace museum. Click here for museum tickets."},
                        "attractions")


@pytest.mark.asyncio
async def test_local_provider_never_calls_cloud(monkeypatch, local):
    requests = []

    async def mock_post(self, url, *, json, **kwargs):
        requests.append((url, json))
        assert url in ("http://127.0.0.1:11434/api/chat", "http://127.0.0.1:11434/api/show")
        assert "headers" not in kwargs
        result = {}
        if url.endswith("/chat"):
            if "format" in json:
                msg = '{"findings":[{"subject":"City Palace","field":"why_worth_it","value":"Royal palace","references":[1]}]}'
            else:
                msg = "Example local response"
            result = {"message": {"content": msg}, "done": True, "eval_count": 9}
        return httpx.Response(200, json=result, request=httpx.Request("POST", url))

    async def fake_sources(*args):
        return {SITE: "City Palace is a royal palace in the walled city."}, 2

    monkeypatch.setattr(httpx.AsyncClient, "post", mock_post)
    monkeypatch.setattr(local_search, "_sources", fake_sources)
    result = await discovery.discover("Jaipur", "English", "attractions", pages=Pages())
    assert result.usage["provider"] == "ollama" and result.findings[0].evidence[0].url == SITE
    service = AIService()
    assert service.client is None
    assert await service.ask("Travel", "Jaipur") == "Example local response"
    assert [c async for c in service.ask_stream("Travel", "Jaipur")] == ["Example local response"]
    reply = await respond(PlanningTask(task="companion", input="Jaipur"), Member("test", False, ""), local)
    assert reply["output"][0]["content"][0]["text"] == "Example local response"
    assert all(payload["model"] == "gemma3:4b" for _, payload in requests)
    assert len(requests) == 8


@pytest.mark.asyncio
async def test_no_paid_fallback_on_server_errors(monkeypatch, local):
    attempts = []

    async def unavailable(self, url, **kwargs):
        attempts.append(url)
        raise httpx.ConnectError("offline")

    monkeypatch.setattr(httpx.AsyncClient, "post", unavailable)
    with pytest.raises(HTTPException) as exc:
        await respond(PlanningTask(task="companion", input="Jaipur"), Member("test", False, ""), local)
    assert exc.value.status_code == 503 and attempts == ["http://127.0.0.1:11434/api/show"]
    monkeypatch.setattr(settings, "ollama_model", "other:cloud")
    with pytest.raises(LocalError):
        await generate("Travel", "Test")
    with pytest.raises(LocalError):
        local_url("https://ollama.com:443", "ollama")
    with pytest.raises(LocalError):
        local_url("http://localhost:11434@other.example:90", "ollama")


@pytest.mark.asyncio
async def test_private_editor_never_reaches_supabase(local, monkeypatch):
    assert isinstance(local, LocalStore)
    app = create_studio()
    transport = httpx.ASGITransport(app=app, client=("127.0.0.1", 11111))
    base = "http://127.0.0.1:8198"
    path = "/api/v1/research/"
    async with httpx.AsyncClient(transport=transport, base_url=base) as client:
        assert (await client.get(path + "runs")).status_code == 403
        assert (await client.get("/", headers={"Host": "other.example"})).status_code == 403
        assert (await client.get("/")).status_code == 200
        client.headers.update({"X-Raaste-Studio": "local"})
        assert (await client.get(path + "reports")).status_code == 404
        assert (await client.get(path + "runs")).json() == []
        assert (await client.post(path + "runs", json={"destination": "Jaipur"})).status_code == 403
        client.headers.update({"Origin": base})
        assert (await client.post(path + "runs", json={"destination": "Jaipur"})).status_code == 201
        assert (await client.post(path + "responses", json={})).status_code == 404
        assert (await client.get(path + "runs", headers={"Sec-Fetch-Site": "cross-site"})).status_code == 403
    monkeypatch.setattr(settings, "app_env", "production")
    with pytest.raises(RuntimeError):
        create_studio()
    monkeypatch.setattr(settings, "app_env", "development")
    monkeypatch.setattr(settings, "ai_provider", "openai")
    with pytest.raises(RuntimeError):
        create_studio()

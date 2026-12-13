import asyncio
import json
from datetime import date, timedelta
from uuid import uuid4

import pytest
from fastapi import HTTPException

from app.api.v1.endpoints import research
from app.config import settings
from app.main import app
from app.research import auth, worker
from app.research.auth import Member, member
from app.research.discovery import FIELDS, Finding, SearchError, SearchResult, parse_result
from app.research.editorial import build_publication, check_claims, collect, decide, grade
from app.research.sources import Pages, _download, canonical, normalized, VisibleText
from app.research.store import PUBLICATIONS, RUNS, LocalStore, get_store
from tests.research_fixture import FARE, MENU, QUOTE, SITE, TRIP, TRIP_ID, USER_ID, fixture_read

ROOT = "/api/v1/research"
ADMIN = Member(USER_ID, True, "fixture")
USER = Member(str(uuid4()), False, "fixture")


@pytest.fixture
def store(tmp_path, monkeypatch):
    db = LocalStore(tmp_path / "research.sqlite3")
    app.dependency_overrides[get_store] = lambda: db
    app.dependency_overrides[member] = lambda: ADMIN
    monkeypatch.setattr(settings, "research_daily_limit", 6)
    monkeypatch.setattr(settings, "research_check_places", False)
    monkeypatch.setattr(settings, "research_trusted_hosts", "")
    monkeypatch.setattr(Pages, "read", fixture_read)
    monkeypatch.setattr(worker, "discover", search)
    yield db
    app.dependency_overrides.pop(get_store, None)
    app.dependency_overrides.pop(member, None)


def finding(subject="City Palace", field="why_worth_it", value="A palace in the walled city", url=SITE, excerpt=QUOTE):
    return Finding(subject=subject, field=field, value=value, evidence=[{"url": url, "excerpt": excerpt}])


async def search(destination, languages, section, **kwargs):
    rows = [finding("City Palace", FIELDS[section][0])]
    if section == "restaurants":
        rows = [finding("Example Kitchen", "speciality", "Lunch", excerpt=MENU),
                finding("Example Kitchen", "jain_available", "restaurant_confirmed", excerpt=MENU)]
    return SearchResult(rows, {SITE}, {"input_tokens": 10, "output_tokens": 2, "web_calls": 1})


def create(client):
    response = client.post(ROOT + "/runs", json={"destination": "Jaipur, Rajasthan"})
    assert response.status_code == 201, response.text
    return ROOT + "/runs/" + response.json()["id"]


def test_permissions(client, store):
    app.dependency_overrides[member] = lambda: USER
    assert not client.get(ROOT + "/me").json()["editor"]
    assert client.post(ROOT + "/runs", json={"destination": "Hyderabad"}).status_code == 403
    assert client.get(ROOT + "/reports").status_code == 403
    assert client.get(ROOT + "/runs").status_code == 403
    assert client.get(ROOT + "/catalog").json() == []
    del app.dependency_overrides[member]
    assert client.get(ROOT + "/runs").status_code in (401, 403)


@pytest.mark.asyncio
async def test_identity_requires_confirmed_allowlisted_email(monkeypatch):
    data = {"id": USER_ID, "email": "editor@example.test", "user_metadata": {"admin": True}}

    async def identity(*args):
        return data

    monkeypatch.setattr(auth, "as_member", identity)
    monkeypatch.setattr(settings, "research_admin_emails", "EDITOR@example.test")
    credentials = auth.HTTPAuthorizationCredentials(scheme="Bearer", credentials="sample")
    assert not (await auth.member(credentials)).admin
    data["email_confirmed_at"] = "today"
    assert (await auth.member(credentials)).admin
    data["email"] = "stranger@example.test"
    assert not (await auth.member(credentials)).admin


def test_full_review_flow(client, store):
    url = create(client)
    assert client.post(ROOT + "/runs", json={"destination": "Jaipur, Rajasthan"}).status_code == 409
    assert client.post(url + "/publish", json={"version": 1}).status_code == 409
    assert asyncio.run(worker.tick(store))
    run = client.get(url).json()
    assert run["status"] == "review"
    assert run["counts"] == {"pending": 7}
    assert client.post(url + "/preview", json={"version": run["version"]}).status_code == 422
    assert client.get(ROOT + "/catalog").json() == []
    simple = [c["id"] for c in run["claims"] if c["batchable"]]
    review = {"ids": simple, "decision": "approved", "version": run["version"]}
    assert client.post(url + "/review", json=review).status_code == 200
    assert client.post(url + "/review", json=review).status_code == 409
    sensitive = next(c for c in run["claims"] if not c["batchable"])
    review.update(ids=[sensitive["id"]], version=run["version"]+1)
    assert client.post(url + "/review", json=review).status_code == 422
    review["note"] = "Checked operator and branch"
    updated = client.post(url + "/review", json=review)
    assert updated.status_code == 200
    revision = {"version": updated.json()["version"]}
    preview = client.post(url + "/preview", json=revision).json()
    doc = preview["document"]
    assert doc["restaurantResearch"]["restaurants"][0]["dietary_tags"]["jain_available"] is True
    assert not doc["restaurantResearch"]["restaurants"][0]["dietary_tags"]["halal"]
    assert "excerpt" not in json.dumps(doc) and USER_ID not in json.dumps(doc)
    assert "Checked operator" not in json.dumps(doc)
    assert len(doc["provenance"]) == 7
    assert client.post(url + "/publish", json=revision).status_code == 200
    assert client.post(url + "/publish", json=revision).status_code == 409
    assert client.get(ROOT + "/catalog/jaipur-rajasthan").json()["document"] == doc
    catalog = client.get(ROOT + "/catalog").json()
    assert len(catalog) == 1 and "document" not in catalog[0]
    # A new search cannot delete the existing production edition.
    draft = create(client)
    assert client.post(draft + "/discard", json={"version": 1}).status_code == 200
    assert client.get(ROOT + "/catalog/jaipur-rajasthan").json()["document"] == doc


def test_failed_search_manual_recovery(client, store, monkeypatch):
    calls = []

    async def fail(*args, **kwargs):
        calls.append(args)
        raise SearchError("OpenAI account quota exhausted.")

    monkeypatch.setattr(worker, "discover", fail)
    url = create(client)
    asyncio.run(worker.tick(store))
    current = client.get(url).json()
    assert len(calls) == 1 and current["status"] == "failed"
    manual = {"section": "attractions", "version": current["version"], "finding": finding().model_dump()}
    assert client.post(url + "/correct", json=manual).status_code == 200
    updated = client.get(url).json()
    assert updated["claims"][0]["manual"] and updated["counts"]["pending"] == 1
    manual.update(version=updated["version"], finding=finding(excerpt="Invented claim").model_dump())
    assert client.post(url + "/correct", json=manual).status_code == 422
    assert client.post(url + "/retry", json={"section": "restaurants", "version": updated["version"]}).status_code == 200


@pytest.mark.asyncio
async def test_untrusted_missing_and_conflicting_evidence(store):
    rows = [finding(field="entry_fee", value=v, excerpt=FARE) for v in ("100", "200")]
    rows += [finding("Unknown", url="https://invented.example/"),
             finding("Missing", excerpt="Invented quote")]
    claims = await collect(SearchResult(rows, {SITE}, {}), "attractions", "Jaipur", Pages())
    assert [c["status"] for c in claims] == ["conflicting", "conflicting", "unverified", "unverified"]
    assert not claims[2]["evidence"]
    with pytest.raises(ValueError):
        decide(claims, {claims[0]["id"]}, "approved", USER_ID, "checked")
    decide(claims, {claims[1]["id"]}, "rejected", USER_ID, "")
    assert claims[0]["eligible"]
    decide(claims, {claims[0]["id"]}, "approved", USER_ID, "checked")
    claims[0]["expires_on"] = date.today().isoformat()
    check_claims(claims)
    assert claims[0]["decision"] == "pending" and claims[0]["status"] == "expired"


@pytest.mark.asyncio
async def test_no_diet_inference_or_syndication(store):
    claim = {"field": "halal", "value": "restaurant_confirmed", "evidence": [
        {"matched": True, "official": False, "url": "https://other.example/", "excerpt": "text"},
        {"matched": True, "official": False, "url": "https://copy.example/", "excerpt": "text"},
    ]}
    assert grade(claim) == "needs_operator"
    claim["value"] = "yes"
    assert grade(claim) == "unverified"
    claim.update(field="local_tip")
    assert grade(claim) == "community"
    claim["evidence"][1]["excerpt"] = "another source"
    assert grade(claim) == "multiple_sources"
    claim["evidence"][1]["url"] = "https://a.other.example/"
    assert grade(claim) == "community"


@pytest.mark.asyncio
async def test_refresh_requires_another_approval(store):
    row = worker.new_run("Jaipur", "English", ADMIN.id)
    row["status"] = "review"
    claims = await collect(SearchResult([finding()], {SITE}, {}), "attractions", "Jaipur", Pages())
    claims[0]["expires_on"] = (date.today() + timedelta(days=1)).isoformat()
    decide(claims, {claims[0]["id"]}, "approved", ADMIN.id, "")
    row["data"]["claims"] = claims
    row = await store.insert(RUNS, row)
    await store.publish(row, build_publication(row), ADMIN.id)
    await worker.tick(store, refresh=True)
    draft = (await store.list(RUNS))[0]
    assert draft["status"] == "review" and draft["data"]["claims"][0]["decision"] == "pending"
    assert (await store.list(PUBLICATIONS))[0]["run_id"] == row["id"]
    await worker.queue_refreshes(store)
    assert len(await store.list(RUNS)) == 2


def test_reports_are_private_and_deduplicated(client, store, monkeypatch):
    async def trip(user, trip_id):
        if str(trip_id) != TRIP_ID:
            raise HTTPException(404)
        return TRIP

    monkeypatch.setattr(research, "owned_trip", trip)
    data = {"trip_id": TRIP_ID, "subject": "City Palace", "topic": "wait", "answer": "15–30 min"}
    assert client.post(ROOT + "/reports", json={**data, "trip_id": str(uuid4())}).status_code == 404
    assert client.post(ROOT + "/reports", json={**data, "subject": "unrelated"}).status_code == 422
    assert client.post(ROOT + "/reports", json=data).status_code == 201
    assert client.post(ROOT + "/reports", json=data).status_code == 409
    app.dependency_overrides[member] = lambda: USER
    assert client.post(ROOT + "/reports", json=data).status_code == 201
    app.dependency_overrides[member] = lambda: ADMIN
    results = client.get(ROOT + "/reports").json()
    assert not results["signals"] and len(results["pending"]) == 2
    for r in results["pending"]:
        assert "user_id" not in r and "trip_id" not in r
        assert client.post(ROOT + "/reports/" + r["id"], json={"version": 1, "decision": "accepted"}).status_code == 200
    assert client.get(ROOT + "/reports").json()["signals"][0]["travellers"] == 2
    assert client.get(ROOT + "/catalog").json() == []


def test_search_response_must_have_provider_sources():
    text = json.dumps({"findings": [finding().model_dump(), {"bad": "format"}]})
    payload = {"status": "completed", "output": [
        {"type": "message", "content": [{"type": "output_text", "text": text}]}
    ]}
    with pytest.raises(SearchError):
        parse_result(payload, "attractions")
    payload["output"].append({"type": "web_search_call", "action": {"sources": [{"url": SITE}]}})
    result = parse_result(payload, "attractions")
    assert len(result.findings) == 1 and result.sources == {SITE} and result.skipped == 1


@pytest.mark.asyncio
async def test_page_reader():
    assert canonical("http://public.example/") == ""
    assert canonical("https://localhost/") == ""
    assert canonical("https://user@public.example/") == ""
    assert canonical("https://public.example:8000/") == ""
    assert canonical(SITE + "?utm_source=test#fragment") == SITE
    with pytest.raises(ValueError):
        await _download("https://127.0.0.1/")
    parser = VisibleText()
    parser.feed("<script>fake</script><p>Local <b>tip</b></p>")
    assert normalized(" ".join(parser.chunks)) == "local tip"


def test_untrusted_client_cannot_select_model_or_tools(client, store):
    for field in ("model", "tools", "api_key"):
        response = client.post(ROOT + "/responses", json={"task": "trip_checklist", "input": "test", field: "no"})
        assert response.status_code == 422

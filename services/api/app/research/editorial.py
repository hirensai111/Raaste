"""Trust rules and conversion to the two existing Raaste research documents."""
import asyncio
import re
from collections import Counter, defaultdict
from datetime import date, timedelta
from uuid import uuid4

from app.research.discovery import DIETS, DIET_VALUES, SearchResult
from app.research.sources import Pages, authority, canonical, normalized, places_signal, site
from app.research.support import assess

VOLATILE = {"opening_hours", "closed", "seasonal_closure", "hours", "festival"}
MONTHLY = {"entry_fee", "price_for_two", "price_range", "fare", "route", "payment", *DIETS}
OPINION = {"local_tip", "crowd_reality", "wait_time_reality", "avoid_when", "time_needed",
           "best_time_to_visit", "why_worth_it", "shopping", "itinerary"}
RESTRICTED = {"entry_fee", "fare", "closed", "seasonal_closure", "hours", "opening_hours", *DIETS}


def expiry(field):
    days = 7 if field in VOLATILE else 30 if field in MONTHLY else 90
    return (date.today() + timedelta(days=days)).isoformat()


def key(claim):
    return claim["section"], normalized(claim["subject"]), claim["field"]


def coordinates(value):
    try:
        lat, lon = map(float, value.split(","))
        if 6 <= lat <= 38 and 68 <= lon <= 98:
            return {"lat": lat, "lng": lon}
    except (ValueError, TypeError):
        pass
    return None


def valid_value(field, value):
    if field in DIETS:
        return value in DIET_VALUES and value != "unknown"
    if field == "coordinates":
        return coordinates(value) is not None
    if field == "closed":
        return value in ("yes", "no")
    return bool(value.strip())


def grade(claim):
    matched = [s for s in claim["evidence"] if s["matched"] and s.get("supports", True)]
    if not matched or not valid_value(claim["field"], claim["value"]):
        return "unverified"
    if claim["field"] in DIETS and claim["value"] == "community_reported":
        return "community"
    if any(s["official"] for s in matched):
        return "official"
    if claim["field"] in RESTRICTED:
        return "needs_operator"
    if len({site(s["url"]) for s in matched}) > 1 and len({normalized(s["excerpt"]) for s in matched}) > 1:
        return "multiple_sources"
    return "community" if claim["field"] in OPINION else "single_source"


def check_claims(claims):
    """Never trust a model-provided verification label, even for a matched quote."""
    values = defaultdict(set)
    for c in claims:
        if c["decision"] != "rejected":
            values[key(c)].add(normalized(c["value"]))
    for c in claims:
        assess(c)
        c["grade"] = grade(c)
        if not valid_value(c["field"], c["value"]):
            c["reason"] = "This value is not valid for the selected field."
        elif c["grade"] == "needs_operator":
            c["reason"] = "A trusted operator source is required for this detail."
        if c["expires_on"] <= date.today().isoformat():
            c["status"] = "expired"
        elif len(values[key(c)]) > 1 and c["decision"] != "rejected":
            c["status"] = "conflicting"
        else:
            c["status"] = c["grade"]
        c["eligible"] = c["status"] not in {"conflicting", "expired", "unverified", "needs_operator"}
        c["batchable"] = (c["status"] == "official" and c["field"] not in RESTRICTED
                          and all(s["supports"] for s in c["evidence"])
                          and not c["places"].get("signal", "").startswith("Check"))
        if not c["eligible"] and c["decision"] == "approved":
            c["decision"] = "pending"
            c.pop("review", None)


async def collect(result: SearchResult, section, city, pages: Pages, *, manual=False):
    urls = {canonical(e.url) for f in result.findings for e in f.evidence}
    urls = sorted((urls & result.sources) - {""})[:24]
    bodies = dict(zip(urls, await asyncio.gather(*(pages.read(u) for u in urls))))
    signals = {}
    if section in ("attractions", "restaurants"):
        for subject in dict.fromkeys(f.subject for f in result.findings):
            signals[subject] = await places_signal(subject, city)
    claims = {}
    for item in result.findings:
        k = normalized(item.subject), item.field, normalized(item.value)
        c = claims.setdefault(k, {
            "id": str(uuid4()), "subject": item.subject, "section": section,
            "field": item.field, "value": item.value, "decision": "pending",
            "checked_on": date.today().isoformat(), "expires_on": expiry(item.field),
            "evidence": [], "places": signals.get(item.subject, {}), "manual": manual,
        })
        for evidence in item.evidence:
            url = canonical(evidence.url)
            if not url or url not in result.sources:
                continue
            excerpt = normalized(evidence.excerpt)
            matched = len(excerpt) >= 6 and excerpt in bodies.get(url, "")
            source = {"url": url, "excerpt": evidence.excerpt, "matched": matched,
                      "official": authority(url)}
            if source not in c["evidence"]:
                c["evidence"].append(source)
    candidates = list(claims.values())
    check_claims(candidates)
    return candidates


def decide(claims, ids, decision, actor, note):
    check_claims(claims)
    selected = [c for c in claims if c["id"] in ids]
    if len(selected) != len(set(ids)):
        raise ValueError("Unknown finding. Reload this review.")
    if decision == "approved":
        if any(not c["eligible"] for c in selected):
            raise ValueError("Resolve contradictions, expiry and missing evidence first.")
        if len(selected) > 1 and any(not c["batchable"] for c in selected):
            raise ValueError("Check sensitive or non-official claims individually.")
        if not note.strip() and any(c["field"] in RESTRICTED or c["status"] == "multiple_sources"
                                    or c["places"].get("signal", "").startswith("Check") for c in selected):
            raise ValueError("Record what you verified, including source independence or branch if relevant.")
    for c in selected:
        c["decision"] = decision
        c["review"] = {"by": actor, "on": date.today().isoformat(), "note": note.strip()}
    check_claims(claims)


def build_publication(run):
    claims = run["data"]["claims"]
    check_claims(claims)
    if any(c["decision"] == "pending" for c in claims):
        raise ValueError("Review or reject all pending findings first.")
    approved = [c for c in claims if c["decision"] == "approved" and c["eligible"] and c.get("review")]
    if not approved:
        raise ValueError("There is no approved evidence.")
    name = run["destination"].split(",")[0].strip()
    state = run["destination"].partition(",")[2].strip()
    research = {"destination": {"name": name, "state": state}, "attractions": []}
    food = {"destination": name, "restaurants": []}
    provenance = []
    places = {}
    tips = defaultdict(list)
    start = None
    closed = {(c["section"], normalized(c["subject"])) for c in approved
              if c["field"] == "closed" and c["value"] == "yes"}
    for c in approved:
        section, subject, field, value = (c[k] for k in ("section", "subject", "field", "value"))
        status = {"official": "verified", "multiple_sources": "corroborated",
                  "single_source": "reviewed", "community": "community_reported"}[c["grade"]]
        provenance.append({"subject": subject, "section": section, "field": field, "status": status,
                           "checked_on": c["checked_on"], "expires_on": c["expires_on"],
                           "value": value, "sources": [s["url"] for s in c["evidence"] if s["supports"]]})
        if status == "community_reported" and field not in DIETS:
            value = "Traveller report: " + value
        if section in ("attractions", "restaurants"):
            ident = (section, normalized(subject))
            if ident in closed or field == "closed":
                continue
            place = places.setdefault(ident, {"name": subject})
            if field == "coordinates":
                coords = coordinates(value)
                start = start or coords
                place.setdefault("coordinates" if section == "attractions" else "location", {}).update(coords)
            elif field in DIETS:
                place.setdefault("dietary_status", {})[field] = value
            elif field in ("area", "address"):
                place.setdefault("location", {})[field] = value
            elif field in ("parking", "payment"):
                place.setdefault("practical", {})[field] = value
            else:
                place[field] = value
        elif field in ("airport", "railway_station"):
            research.setdefault("how_to_reach", {})["nearest_" + field] = {"name": value}
        else:
            area = {"local": "local_knowledge", "seasonal": "when_to_visit",
                    "transport": "local_transport", "accommodation": "accommodation"}[section]
            if field == "itinerary":
                area = "itinerary_framework"
            elif field == "cash_vs_upi":
                area = "money"
            elif field == "packing":
                area, field = "packing", "essentials_specific_to_destination"
            tips[area, field].append(f"{subject} — {value}")
    for (area, field), values in tips.items():
        research.setdefault(area, {})[field] = (values if field in ("scam_warnings", "essentials_specific_to_destination")
                                                else " ".join(values))
    for (section, _), place in places.items():
        if section == "attractions":
            research["attractions"].append(place)
        else:
            statuses = place.setdefault("dietary_status", {})
            place["dietary_tags"] = {k: statuses.setdefault(k, "unknown") in ("restaurant_confirmed", "certified")
                                     for k in DIETS}
            place["type"] = "restaurant"
            food["restaurants"].append(place)
    if not research["attractions"]:
        raise ValueError("Approve at least one open attraction to enable trip planning.")
    research["data_quality"] = {"reviewed_on": date.today().isoformat(),
                                "fields_needing_verification": ["Verify prices and opening hours before departure."]}
    return {"slug": run["slug"], "run_id": run["id"], "name": name, "state": state,
            "lat": start and start["lat"], "lon": start and start["lng"],
            "expires_on": min(c["expires_on"] for c in approved),
            "document": {"research": research, "restaurantResearch": food, "provenance": provenance}}


def summary(run):
    data = run["data"]
    check_claims(data["claims"])
    return {**{k: v for k, v in run.items() if k != "data"},
            "sections": data["sections"], "errors": data["errors"], "usage": data["usage"],
            "counts": dict(Counter(c["decision"] for c in data["claims"])),
            "status_counts": dict(Counter(c["status"] for c in data["claims"]))}

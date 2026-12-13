"""Conservative evidence checks. Passing these tests still requires editorial review."""
import re
import unicodedata
from decimal import Decimal

from app.research.discovery import DIETS
from app.research.sources import normalized

DIET_TERMS = {
    "halal": r"\bhalaal\b|\bhalal\b|हलाल",
    "veg_only": r"\bpure veg(?:etarian)?\b|\b(?:only|strictly|100%) vegetarian\b|\bvegetarian.only\b|शुद्ध शाकाहारी",
    "jain_available": r"\bjain\b|जैन",
    "vegan_options": r"\bvegan\b|वीगन",
    "non_veg_available": r"\bnon[- ]?veg(?:etarian)?\b|\b(?:chicken|mutton|meat|pork|fish)\b|मांसाहारी",
}
NEGATIVE = re.compile(r"\b(?:no|not|never|without|cannot|unavailable|isn['’]t)\b|नहीं")
CERTIFICATE = re.compile(r"\b(?:certif(?:ied|icate|ication)s?|licen[cs]ed)\b|प्रमाणित")
GENERIC = {"the", "and", "are", "that", "with", "for", "this", "from", "can", "has", "have", "you",
           "your", "was", "they", "there", "its", "into", "about", "one", "also", "which", "known",
           "near", "place", "visit", "offers", "located", "attraction", "more", "includes", "called"}
VAGUE = {"hotel", "restaurant", "food", "items", "ready", "eat", "breakfast", "lunch", "dinner",
         "menu", "cuisine", "coffee", "cafe", "vegetarian", "options", "time", "hours", "price",
         "speciality", "city", "shop", "opening", "available", "vegan", "vegetable", "indian",
         "non", "dining", "services", "meal", "meals", "local", "cooking"}


def _numbers(text):
    text = "".join(str(unicodedata.decimal(c)) if c.isdecimal() else c for c in normalized(text))
    text = re.sub(r"(?<=\d),(?=\d{2,3}(?:\D|$))", "", text)
    return {Decimal(n) for n in re.findall(r"\d+(?:\.\d+)?", text)}


def _words(value):
    return {w for w in re.findall(r"[\w\u0900-\u097f]+", normalized(value))
            if len(w) > 2 and not w.isnumeric() and w not in GENERIC}


def _problem(claim, quote):
    field, section = claim["field"], claim["section"]
    value = normalized(claim["value"])
    subject = normalized(claim["subject"])
    quote = normalized(quote)
    if field == "coordinates":
        numbers = _numbers(value.replace(",", " "))
        if len(numbers) != 2 or not numbers.issubset(_numbers(quote.replace(",", " "))):
            return "Both coordinates must appear in the cited passage."
    elif not _numbers(value).issubset(_numbers(quote)):
        return "A number in the finding is missing from this passage."
    if section in {"restaurants", "attractions"}:
        # A quote about a neighbouring venue cannot support a place card.
        title_words = _words(subject)
        if not title_words or not title_words.issubset(_words(quote)):
            return "This passage does not identify the named place. Include the name and fact in one excerpt."
        if section == "restaurants" and (
            not title_words - VAGUE or subject.endswith((" cuisine", " menu", " opening hours", " food items"))
        ):
            return "Use the exact name of a restaurant or branch, not a menu or food category."
        if field == "speciality" and not _words(value) - title_words:
            return "A restaurant name alone does not establish a speciality."
    if field in DIETS:
        if not re.search(DIET_TERMS[field], quote):
            return "The excerpt must explicitly describe this dietary option."
        if value == "certified" and not CERTIFICATE.search(quote):
            return "The source does not mention certification."
        if value in {"restaurant_confirmed", "certified"} and NEGATIVE.search(quote):
            return "The passage contains a possible exception. Supply a clear statement from the operator."
        if value == "unavailable" and not NEGATIVE.search(quote):
            return "Unavailability needs an explicit statement."
        return ""
    if field == "closed":
        if not re.search(r"\b(?:clos(?:ed|ure|ing)|open|reopened|operational)\b|बंद|खुला", quote):
            return "The excerpt does not describe an opening or closure."
        return ""
    if field == "airport" and ("airport" not in value or "airport" not in quote):
        return "Use a confirmed airport name."
    if field == "railway_station" and not re.search(r"\b(?:station|junction|railway|terminus|terminal)\b", quote):
        return "Use a confirmed station name."
    if section == "transport" and field != "fare" and re.search(r"\bfares?\b|₹|/-|\binr\b", value):
        return "Use the fare field and state the exact route or service."
    if field in ("local_tip", "why_worth_it") and len(value) < 12:
        return "Provide a specific, useful detail."
    statement = _words(value)
    if statement and len(statement & _words(quote)) / len(statement) < 0.60:
        return "The wording is too far from the cited passage. Check the fact and provide a closer excerpt."
    if re.search(r"\b(?:closed|prohibited|banned|never|cannot|no longer|permanently)\b", quote) and not re.search(
            r"\b(?:closed|prohibited|banned|never|cannot|no longer|permanently)\b", value):
        return "The passage contains a potential closure or restriction missing from this finding."
    return ""


def assess(claim):
    problems = []
    for src in claim["evidence"]:
        reason = (_problem(claim, src["excerpt"]) if src["matched"]
                  else "The exact excerpt could not be found on the source page.")
        src["supports"] = not reason
        src["reason"] = reason
        if reason:
            problems.append(reason)
    claim["reason"] = "" if any(s["supports"] for s in claim["evidence"]) else (
        problems[0] if problems else "No traceable passage was supplied.")

"""Require local, dated evidence for requests to go to a cinema."""
import re
from datetime import date

from fastapi import HTTPException

TITLE = re.compile(r"\b(?:movies?|films?|cinemas?|theat(?:er|re)s?|show\s*times?)\b", re.I)
CLOCK = re.compile(r"\b(?:[01]?\d|2[0-3]):[0-5]\d(?:\s*[ap]\.?m\.?)?\b", re.I)
DATE = re.compile(r"\b\d{4}-\d{2}-\d{2}\b")


def requested(text):
    return (TITLE.search(text) and not re.search(
        r"\b(?:netflix|at home|streaming|ott|screenplay|movie review|movie script)\b", text, re.I)
        and re.search(r"\b(?:tonight|today|tomorrow|nearby|near me|show\s*times?|"
                      r"movie night|tickets?|now showing|showings?|city:|"
                      r"go (?:out )?(?:to |for )(?:a |the )?(?:movie|theatre|theater|cinema))\b", text, re.I))


def details(text):
    city = (re.search(r"\bcity\s*:\s*([^\d,;.!?\n:]+)", text, re.I)
            or re.search(r"\bin\s+([^\d,;.!?\n:]+)", text, re.I))
    name = re.split(r"\s+(?:tonight|today|tomorrow|on|after|before|at|for|date|this)\b",
                    city[1].strip(), flags=re.I)[0].strip() if city else ""
    stamp = DATE.search(text)
    try:
        day = date.fromisoformat(stamp[0]) if stamp else None
    except ValueError:
        day = None
    if not day or not re.fullmatch(r"[^\W\d_][\w .'-]{1,59}", name) or name.lower() in (
            "the", "a", "the city", "my city", "my area", "cinema", "theatre", "theater"):
        raise HTTPException(422, "Which city and local date? Add City: your city; Date: YYYY-MM-DD "
                                 "to your request and enable public web searches in Plan settings.")
    return name, day


def plan(req):
    name, day = details(req.text)
    if not req.web:
        raise HTTPException(422, "Enable public web searches in Plan settings to look up local showtimes.")
    steps = [{"role": "Search", "query": f"{name} cinema movie showtimes {day.isoformat()}"},
             {"role": "Planning"}]
    if req.depth == "Deep":
        steps.append({"role": "Review"})
    if req.depth != "Quick":
        steps.append({"role": "Report"})
    return steps


def matches(text, city, day):
    dates = [day.isoformat()]
    for fmt in ("%d %b %Y", "%d %B %Y", "%b %d %Y", "%B %d %Y"):
        dates.append(day.strftime(fmt).replace(" 0", " ").lstrip("0"))
    normalized = re.sub(r"\b0(?=\d\b)", "", " ".join(text.replace(",", " ").split()))
    return (re.search(r"\b" + re.escape(city) + r"\b", text, re.I) and TITLE.search(text) and CLOCK.search(text)
            and any(d.casefold() in normalized.casefold() or d in text for d in dates))


def supports(draft, evidence, city, day):
    if not matches(re.sub(r"https?://\S+", "", draft), city, day):
        return False
    valid = set()
    for block in evidence.split("\n\n"):
        rows = block.splitlines()
        if len(rows) < 3 or rows[1] not in draft:
            continue
        listing = rows[0] + " " + " ".join(rows[2:])
        if matches(listing, city, day):
            valid.update(times(listing))
    return times(draft).issubset(valid) and bool(valid)


def times(text):
    return {re.sub(r"[ .]", "", t.lower()).lstrip("0") for t in CLOCK.findall(text)}

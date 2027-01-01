"""Fetch live search excerpts and article text. Never fetch arbitrary result URLs."""
import asyncio
import re
from urllib.parse import quote, urlsplit

import httpx
from ddgs import DDGS


def _results(query: str) -> list[dict]:
    try:
        return DDGS(timeout=7).text(query, backend="bing,yahoo,google", max_results=6)
    except Exception:
        return []


async def _article(query: str) -> list[dict]:
    try:
        async with httpx.AsyncClient(timeout=7, follow_redirects=True) as client:
            response = await client.get(
                "https://en.wikipedia.org/api/rest_v1/page/summary/" +
                quote(query.replace(" ", "_"), safe=""),
                headers={"User-Agent": "ElderWand/1.0 (https://elder-wand.onrender.com)"},
            )
            response.raise_for_status()
            page = response.json()
            if page.get("type") == "disambiguation":
                return []
            return [{"title": page["title"], "body": page["extract"],
                     "href": page["content_urls"]["desktop"]["page"]}]
    except (httpx.HTTPError, KeyError, ValueError, TypeError):
        return []


async def retrieve(query: str, *, accept=None) -> list[dict]:
    query = re.sub(r"^(?:what is|what are|define|explain)\s+", "", query.strip(), flags=re.I)
    query = query.rstrip("?. ")[:350]
    if not query:
        return []
    from app.services.context_dev import search_rows
    rows = await search_rows(query)
    if rows:
        sources = _sources(rows, accept)
        if sources:
            return sources
    try:
        article, results = await asyncio.wait_for(asyncio.gather(
            _article(query), asyncio.to_thread(_results, query)
        ), timeout=16)
    except asyncio.TimeoutError:
        return []
    return _sources(article + results, accept)


def _sources(rows, accept=None):
    sources = []
    seen = set()
    for row in rows:
        url = row.get("href") or ""
        try:
            parsed = urlsplit(url)
        except ValueError:
            continue
        body = " ".join((row.get("body") or "").split())
        if (parsed.scheme != "https" or not parsed.hostname or parsed.username
                or len(body) < 35 or parsed.hostname in seen):
            continue
        source = {"title": (row.get("title") or parsed.hostname)[:150],
                  "url": url, "excerpt": body[:1000]}
        if accept is not None and not accept(source):
            continue
        seen.add(parsed.hostname)
        sources.append(source)
        if len(sources) == 4:
            break
    return sources


def extract(sources: list[dict]) -> str:
    if not sources:
        return "I couldn't retrieve a reliable web result. Try a more specific search."
    first = sources[0]
    text = " ".join(re.split(r"(?<=[.!?])\s+", first["excerpt"])[:2])
    if len(text) > 500:
        text = text[:500].rsplit(" ", 1)[0] + "…"
    return f"According to {urlsplit(first['url']).hostname}, {text}"


async def search(query: str) -> str:
    return extract(await retrieve(query))

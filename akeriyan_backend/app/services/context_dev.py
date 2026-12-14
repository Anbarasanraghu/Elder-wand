"""Context.dev hosted MCP. Only expose explicitly supported operations."""
import asyncio
import json
import re
import time

import httpx

from app.config import settings

TOOLS = {
    "search": ("web-search", "query", {"numResults": 3}),
    "read": ("web-scrape", "url", {}),
    "map": ("web-map", "domain", {"maxLinks": 20}),
    "crawl": ("web-crawl", "url", {"maxPages": 3}),
    "answer": ("web-answers", "task", {}),
    "brand": ("get-brand", "domain", {}),
    "lookup": ("brand-retrieve-unified", "name", {"type": "by_name"}),
    "brands": ("brand-search", "query", {}),
    "style": ("web-styleguide", "domain", {}),
    "company": ("company-search", "query", {}),
    "people": ("people-search", "query", {"type": "semantic"}),
    "enrich": ("people-enrich", "email", {}),
    "news": ("get-news-search", "query", {}),
    "scholar": ("scholar-search", "query", {}),
    "usage": ("get-usage", None, {}),
}
HELP = "Say context followed by a tool and input.\n" + "\n".join(
    f"{alias} {field or ''}" for alias, (_, field, _) in TOOLS.items()
)
_blocked = {}
_cache = {}


def keys():
    return list(dict.fromkeys(k.get_secret_value().strip() for k in (
        settings.context_dev_api_key, settings.context_dev_api_key_2
    ) if k.get_secret_value().strip()))


class Unavailable(Exception):
    pass


async def invoke(alias, args):
    configured = keys()
    if not configured and alias not in ("search", "read"):
        raise Unavailable("Add a Context.dev key to the backend to use this tool.")
    payload = {"jsonrpc": "2.0", "id": 1, "method": "tools/call",
               "params": {"name": TOOLS[alias][0], "arguments": args}}
    async with httpx.AsyncClient(timeout=30) as client:
        for key in configured or [""]:
            if _blocked.get(key, 0) > time.monotonic():
                continue
            headers = {"Accept": "application/json, text/event-stream"}
            if key:
                headers["Authorization"] = f"Bearer {key}"
            response = await client.post("https://mcp.context.dev/mcp",
                                         headers=headers, json=payload)
            status = response.status_code
            if status in (402, 429):
                wait = response.headers.get("Retry-After", "")
                _blocked[key] = time.monotonic() + (int(wait) if wait.isdigit()
                                                    else 300 if status == 402 else 60)
                continue
            if status == 401:
                raise Unavailable("Context.dev authentication failed. Check the backend API key.")
            if status == 403:
                raise Unavailable("Context.dev denied access to this tool.")
            if status != 400:
                response.raise_for_status()
            message = response.json()
            result = message.get("result", {})
            if status == 400 or message.get("error") or result.get("isError"):
                detail = result.get("structuredContent") or message.get("error") or message
                code = detail.get("error_code") if isinstance(detail, dict) else None
                error = json.dumps(detail).lower()
                if alias in ("lookup", "brand") and (code == "NOT_FOUND" or "[not_found]" in error):
                    return {"results": []}
                if code in ("UNAUTHORIZED", "INVALID_API_KEY"):
                    raise Unavailable("Context.dev authentication failed. Check the backend API key.")
                if code == "FORBIDDEN":
                    raise Unavailable("Context.dev denied access to this tool.")
                if re.search(r"insufficient[_ ]credits|out of credits|rate[_ ]limit|quota[_ ]exceeded|credit[_ ]limit", error):
                    _blocked[key] = time.monotonic() + 60
                    continue
                raise Unavailable("Context.dev could not process this lookup. Try a different input.")
            raw = next((item["text"] for item in result["content"]
                        if item.get("type") == "text"), "")
            if not raw:
                raise Unavailable("No text returned.")
            try:
                return json.loads(raw)
            except ValueError:
                return raw
    raise Unavailable("Context.dev usage limit reached. Try again later.")


async def run(alias, value):
    _, field, defaults = TOOLS[alias]
    args = dict(defaults)
    if field:
        args[field] = value
    if field == "url" and not value.startswith(("https://", "http://")):
        args[field] = "https://" + value
    cached = _cache.get(value) if alias == "search" else None
    if cached and cached[0] > time.monotonic():
        return cached[1]
    try:
        data = await asyncio.wait_for(invoke(alias, args), 7 if alias == "search" else 38)
    except (httpx.HTTPError, asyncio.TimeoutError, ValueError, KeyError, TypeError, AttributeError):
        raise Unavailable("Context.dev could not complete the request.") from None
    if alias == "search" and len(str(data)) < 64000:
        if len(_cache) >= 32:
            _cache.pop(next(iter(_cache)))
        _cache[value] = (time.monotonic() + 60, data)
    return data


async def search_rows(query):
    if not keys():
        return []
    try:
        data = await run("search", query)
    except Unavailable:
        return []
    return [{"href": row.get("url"), "title": row.get("title"),
             "body": row.get("description")} for row in results(data)]


def results(data):
    rows = data.get("results") if isinstance(data, dict) else None
    return [row for row in rows if isinstance(row, dict)
            and all(isinstance(row.get(k), str) for k in ("title", "description", "url"))
            ] if isinstance(rows, list) else []


async def command(text):
    parts = text.split(maxsplit=2)
    alias = parts[1].lower() if len(parts) > 1 else ""
    value = parts[2] if len(parts) > 2 else ""
    if alias not in TOOLS or (not value and alias != "usage"):
        return HELP
    if alias == "crawl":
        if not value.startswith("confirm ") or not value[8:].strip():
            return "To start a crawl of up to three pages, say context crawl confirm followed by the URL."
        value = value[8:].strip()
    try:
        data = await run(alias, value)
    except Unavailable as error:
        return str(error)
    if alias == "search" and results(data):
        return "\n\n".join(f"{r['title']}\n{r['description'][:350]}\n{r['url']}"
                           for r in results(data)[:3])
    if isinstance(data, dict):
        data = data.get("markdown") or data.get("answer") or data
    if isinstance(data, dict) and data.get("success") and isinstance(data.get("data"), str):
        data = data["data"]
    output = data if isinstance(data, str) else json.dumps(data, indent=2, ensure_ascii=False)
    return output[:8000] + ("\n[Preview truncated]" if len(output) > 8000 else "")

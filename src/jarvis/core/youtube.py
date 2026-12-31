"""The best YouTube result for a search, without a browser: the results page carries its data as JSON.

Used by play_youtube, so "play the launch video" is one step instead of a search, a screenshot and a
click on a thumbnail. Nothing is signed in and nothing is sent but the search words.
"""
from __future__ import annotations

import json
import logging
import re
import urllib.parse

log = logging.getLogger("jarvis.youtube")

SEARCH = "https://www.youtube.com/results?search_query={q}&sp=EgIQAQ%253D%253D"      # videos only


def parse(html: str, limit: int = 5) -> list[dict]:
    """[{id, title, url, channel, length}] from a results page (pure: unit-tested)."""
    out, seen = [], set()
    m = re.search(r"var ytInitialData = (\{.*?\});</script>", html, re.S)
    if m:
        try:
            data = json.loads(m.group(1))
        except ValueError:
            data = None
        stack = [data]
        while stack and len(out) < limit:
            node = stack.pop(0)
            if isinstance(node, dict):
                vr = node.get("videoRenderer")
                if isinstance(vr, dict) and vr.get("videoId") and vr["videoId"] not in seen:
                    seen.add(vr["videoId"])
                    title = "".join(r.get("text", "") for r in (vr.get("title", {}).get("runs") or []))
                    channel = "".join(r.get("text", "") for r in (vr.get("ownerText", {}).get("runs") or []))
                    out.append({"id": vr["videoId"], "title": title or "a video", "channel": channel,
                                "length": (vr.get("lengthText") or {}).get("simpleText", ""),
                                "url": f"https://www.youtube.com/watch?v={vr['videoId']}"})
                    continue
                stack.extend(node.values())
            elif isinstance(node, list):
                stack.extend(node)
    if not out:                                       # the page changed shape: the ids are still in it
        for vid in re.findall(r'"videoId":"([A-Za-z0-9_-]{11})"', html):
            if vid not in seen:
                seen.add(vid)
                out.append({"id": vid, "title": "a video", "channel": "", "length": "",
                            "url": f"https://www.youtube.com/watch?v={vid}"})
            if len(out) >= limit:
                break
    return out


def first_result(query: str) -> dict | None:
    import httpx

    r = httpx.get(SEARCH.format(q=urllib.parse.quote_plus(query)), timeout=15, follow_redirects=True,
                  headers={"Accept-Language": "en", "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) "
                           "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"})
    r.raise_for_status()
    hits = parse(r.text, 1)
    return hits[0] if hits else None

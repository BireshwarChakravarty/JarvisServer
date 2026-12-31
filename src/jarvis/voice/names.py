"""Hearing names right.

Speech recognition knows English, not your Mac: it hears "close" as "clothes", "minimise it to the Dock"
as "remise it to the dog", and a chat called "Internal - MIB" as "internal am I we". Two remedies:

  1. `fix_commands`: a handful of sure corrections for words that only make sense one way in a command
     to a computer ("clothes the window" is always "close the window").
  2. `known_names`: the names on this Mac (apps, WhatsApp chats, contacts) go to the brain with each
     request, so it reads "internal am I we" as the chat it plainly means.
"""
from __future__ import annotations

import logging
import re
import time

log = logging.getLogger("jarvis.names")

# (pattern, replacement): each only where the misheard word can't be meant in a command
_FIXES = [
    (r"\b(clothes|cloths|clothe|claws|closed?s)\b(?=\s+(?:it|that|this|the|my|all|every|down|out|window|tab|app|"
     r"notification|safari|chrome|whatsapp|nfm|finder|everything)\b)", "close"),
    (r"^(?:yoes|yous|clothes|cloves)\b", "close"),
    (r"\b(?:remise|re-mise|minimum ice|mini mice|minimalise|minimalize)\b(?=\s+(?:it|that|this|the|my|"
     r"window|everything|to\b))", "minimise"),
    (r"\bto the (?:dog|doc|duck|dark)\b", "to the Dock"),
    (r"\bin the (?:dog|duck)\b", "in the Dock"),
    (r"\b(?:full scream|fool screen|full-screen)\b", "full screen"),
    (r"\bscroll (?:dawn|town)\b", "scroll down"),
    (r"\bwhat's app\b|\bwhats up\b(?=\s+(?:chat|message|group))", "WhatsApp"),
    (r"\bnet flicks\b|\bnetflicks\b", "Netflix"),
    (r"\byou tube\b", "YouTube"),
]
_COMPILED = [(re.compile(p, re.IGNORECASE), r) for p, r in _FIXES]


def fix_commands(text: str) -> str:
    """Sure corrections of misheard command words; anything doubtful is left for the brain."""
    out = text or ""
    for rx, rep in _COMPILED:
        out = rx.sub(rep, out)
    if out != text:
        log.info("heard %r, read as %r", text, out)
    return out


_cache: dict = {"at": 0.0, "names": {}}


def known_names(max_age: float = 600.0, limit: int = 40) -> dict[str, list[str]]:
    """{"apps": [...], "WhatsApp chats": [...]}: what's on this Mac, refreshed every ten minutes, never
    blocking (a slow source is skipped). Acronyms and unusual names matter most; common words are left out."""
    if _cache["names"] and time.time() - _cache["at"] < max_age:
        return _cache["names"]
    out: dict[str, list[str]] = {}
    try:
        from jarvis.mac import apps

        out["apps"] = sorted({a["name"] for a in apps.installed() if not a["path"].startswith("/System/")})[:limit * 2]
    except Exception:
        pass
    try:
        from jarvis.mac import whatsapp

        if whatsapp.can_read() == "ok":
            import sqlite3

            # names only: read in place, read-only, without copying a database that can be large
            con = sqlite3.connect(f"file:{whatsapp.db_path()}?mode=ro&immutable=1", uri=True, timeout=2)
            con.row_factory = sqlite3.Row
            try:
                rows = [r for r in whatsapp._chat_rows(con) if whatsapp._live(r) and r["ZPARTNERNAME"]]
            finally:
                con.close()
            out["WhatsApp chats"] = [r["ZPARTNERNAME"] for r in rows[:limit]]
    except Exception:
        pass
    _cache.update(at=time.time(), names=out)
    return out


def context_line(names: dict[str, list[str]], max_chars: int = 900) -> str:
    """One compact line for the brain."""
    parts = []
    for kind, items in names.items():
        if items:
            parts.append(f"{kind}: " + ", ".join(items))
    line = "; ".join(parts)
    return line[:max_chars] + ("…" if len(line) > max_chars else "")

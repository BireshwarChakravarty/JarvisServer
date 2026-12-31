"""Which app you mean: "Netflix" is the app called NFM, "VS Code" is Visual Studio Code.

Looked up, in order: names you've taught him ("Netflix is NFM"), the app's own names (file name,
display name), its bundle identifier ("com.example.netflix-player"), running apps' window titles
("Netflix" in NFM's title bar), then the closest spelling. Installed apps are read from their
Info.plist files once a few minutes, which needs no permission.
"""
from __future__ import annotations

import difflib
import logging
import plistlib
import re
import time
from pathlib import Path

log = logging.getLogger("jarvis.apps")

FOLDERS = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
           str(Path.home() / "Applications"), "/System/Library/CoreServices/Applications"]
# common ways of saying an app's name
BUILTIN_ALIASES = {"vs code": "Visual Studio Code", "vscode": "Visual Studio Code", "code": "Visual Studio Code",
                   "chrome": "Google Chrome", "settings": "System Settings", "system preferences": "System Settings",
                   "preferences": "System Settings", "app store": "App Store", "terminal": "Terminal",
                   "word": "Microsoft Word", "excel": "Microsoft Excel", "powerpoint": "Microsoft PowerPoint",
                   "outlook": "Microsoft Outlook", "teams": "Microsoft Teams", "photoshop": "Adobe Photoshop",
                   "itunes": "Music", "apple music": "Music", "facetime": "FaceTime", "imessage": "Messages",
                   "text edit": "TextEdit", "quicktime": "QuickTime Player", "activity monitor": "Activity Monitor"}
_cache: dict = {"at": 0.0, "apps": []}


def _norm(s: str) -> str:
    return " ".join(re.sub(r"[^a-z0-9]+", " ", (s or "").lower()).split())


def installed(max_age: float = 300.0) -> list[dict]:
    """[{name, display, bundle, path}] for the apps on this Mac."""
    if _cache["apps"] and time.time() - _cache["at"] < max_age:
        return _cache["apps"]
    out, seen = [], set()
    for folder in FOLDERS:
        p = Path(folder)
        if not p.is_dir():
            continue
        for app in sorted(p.glob("*.app")):
            if app.name in seen:
                continue
            seen.add(app.name)
            info = {}
            try:
                with open(app / "Contents" / "Info.plist", "rb") as fh:
                    info = plistlib.load(fh)
            except Exception:
                pass
            out.append({"name": app.stem, "display": str(info.get("CFBundleDisplayName") or info.get("CFBundleName") or ""),
                        "bundle": str(info.get("CFBundleIdentifier") or ""), "path": str(app)})
    _cache.update(at=time.time(), apps=out)
    return out


def aliases(cfg=None, memory=None) -> dict[str, str]:
    """Spoken name → app name: the built-in ones, then config (apps.aliases), then what he's been taught."""
    out = dict(BUILTIN_ALIASES)
    try:
        out.update({_norm(k): v for k, v in ((cfg.get("apps.aliases", {}) if cfg is not None else {}) or {}).items()})
    except Exception:
        pass
    try:
        out.update({_norm(k): v for k, v in ((memory.get("app_aliases", {}) if memory is not None else {}) or {}).items()})
    except Exception:
        pass
    return out


def remember(memory, spoken: str, app: str) -> str:
    known = dict(memory.get("app_aliases", {}) or {})
    known[_norm(spoken)] = app
    memory.set("app_aliases", known)
    return f"Got it: “{spoken}” means {app}."


def forget(memory, spoken: str) -> str:
    known = dict(memory.get("app_aliases", {}) or {})
    known.pop(_norm(spoken), None)
    memory.set("app_aliases", known)
    return f"Forgotten: “{spoken}”."


def match(name: str, apps: list[dict], alias_map: dict[str, str] | None = None,
          titles: list[tuple[str, str]] | None = None) -> tuple[dict | None, list[str]]:
    """(the app meant, or None; other likely names). `titles` are (app name, window title) pairs of
    running apps, for "Netflix" showing in the title bar of an app called NFM. Pure: unit-tested."""
    n = _norm(name)
    if not n:
        return None, []
    by_name = {_norm(a["name"]): a for a in apps}
    want = (alias_map or {}).get(n)
    if want and _norm(want) in by_name:
        return by_name[_norm(want)], []
    if n in by_name:
        return by_name[n], []
    for a in apps:
        if n in (_norm(a["display"]),) or n == _norm(a["bundle"].split(".")[-1]):
            return a, []
    for a in apps:                                   # a word of the bundle id: com.example.netflix-player
        if len(n) >= 4 and n.replace(" ", "") in re.split(r"[.\-_]", a["bundle"].lower()):
            return a, []
    for app_name, title in titles or []:             # what its window says
        if len(n) >= 4 and re.search(rf"\b{re.escape(n)}\b", _norm(title)) and _norm(app_name) in by_name:
            return by_name[_norm(app_name)], []
    starts = [a for a in apps if _norm(a["name"]).startswith(n) or _norm(a["display"]).startswith(n)]
    if len(starts) == 1:
        return starts[0], []
    close = difflib.get_close_matches(n, list(by_name), n=4, cutoff=0.82)
    if close and (len(close) == 1 or difflib.SequenceMatcher(None, n, close[0]).ratio() > 0.92):
        return by_name[close[0]], []
    maybe = difflib.get_close_matches(n, list(by_name), n=5, cutoff=0.5)
    return None, [by_name[m]["name"] for m in maybe] + [a["name"] for a in starts if a["name"] not in maybe][:3]


def window_titles() -> list[tuple[str, str]]:
    """(app, window title) for windows on screen (titles need Screen Recording; without it, none)."""
    try:
        import Quartz

        infos = Quartz.CGWindowListCopyWindowInfo(Quartz.kCGWindowListOptionOnScreenOnly, Quartz.kCGNullWindowID)
        return [(str(w.get("kCGWindowOwnerName", "")), str(w.get("kCGWindowName", "")))
                for w in infos or [] if w.get("kCGWindowName")]
    except Exception:
        return []


def find(name: str, cfg=None, memory=None) -> tuple[dict | None, list[str]]:
    return match(name, installed(), aliases(cfg, memory), window_titles())


def expand(query: str, cfg=None, memory=None) -> str:
    """Put app names in place of the names you use for them ("Netflix in the Dock" → "NFM in the Dock")."""
    q = query or ""
    for spoken, app in sorted(aliases(cfg, memory).items(), key=lambda kv: -len(kv[0])):
        if spoken in BUILTIN_ALIASES:
            continue                                  # only what you've taught him: built-ins rarely clash
        q = re.sub(rf"\b{re.escape(spoken)}\b", app, q, flags=re.IGNORECASE)
    return q

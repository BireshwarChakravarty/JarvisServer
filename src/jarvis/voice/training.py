"""Learning your voice: one short session that makes JARVIS hear you better.

You read eight phrases. From them he learns:
  • who you are (Voice ID: he answers only you, and can tell your voice from his own when you talk over him)
  • what speech recognition gets wrong for you: each phrase is transcribed and compared with what you were
    asked to say, and a consistent mishearing of a name or command ("internal am I we" for "Internal - MIB")
    becomes a correction applied to everything you say from then on
  • how loudly you speak, so a TV or someone across the room isn't taken for you
  • how strongly "Hey Jarvis" registers in your voice

The phrases use the names on your Mac (an app, a WhatsApp chat) and the commands people misheard most.
"""
from __future__ import annotations

import difflib
import re

COMMANDS = ["Hey Jarvis, close the window.", "Hey Jarvis, minimise it to the Dock.", "Hey Jarvis, scroll down a bit.",
            "Hey Jarvis, make it full screen.", "Hey Jarvis, what's on my calendar this afternoon?"]
FALLBACK = ["Hey Jarvis, play some music in the living room.", "Hey Jarvis, remind me to call my mother tomorrow.",
            "Hey Jarvis, how long will it take me to get to work?"]
_COMMON = {"the", "a", "an", "to", "it", "my", "me", "on", "in", "of", "and", "is", "at", "for", "bit", "some"}


def _unusual(name: str) -> bool:
    """A name speech recognition is likely to get wrong: an acronym, a made-up word, a dash or digits."""
    return bool(re.search(r"\b[A-Z]{2,}\b|\d|-|[a-z][A-Z]", name)) or len(name.split()) >= 2


def phrases(apps: list[str] | None = None, chats: list[str] | None = None, total: int = 8) -> list[str]:
    """What to read: the common commands, then your own names (the unusual ones first)."""
    out = list(COMMANDS)
    names_apps = sorted(apps or [], key=lambda n: (not _unusual(n), len(n)))[:2]
    names_chats = sorted(chats or [], key=lambda n: (not _unusual(n), len(n)))[:2]
    for a in names_apps:
        out.append(f"Hey Jarvis, open {a}.")
    for c in names_chats:
        out.append(f"Hey Jarvis, what's new in {c} on WhatsApp?")
    out += FALLBACK
    return out[:total]


def _words(text: str) -> list[str]:
    return re.sub(r"[^a-z0-9' ]+", " ", (text or "").lower()).split()


def _strip_wake(words: list[str]) -> list[str]:
    for i in range(min(4, len(words))):
        if words[i] in ("jarvis", "jarvis's", "service", "travis", "davis", "javis"):
            return words[i + 1:]
    return words


# British and American spellings are the same word, not a mishearing
_SPELLING = {"minimise": "minimize", "minimised": "minimized", "maximise": "maximize", "centre": "center",
             "colour": "color", "favourite": "favorite", "organise": "organize", "customise": "customize",
             "grey": "gray", "programme": "program", "licence": "license", "behaviour": "behavior", "ok": "okay"}


def _same(a: str, b: str) -> bool:
    norm = lambda t: " ".join(_SPELLING.get(w, w) for w in t.replace("-", " ").split())
    return norm(a) == norm(b)


def corrections(expected: str, heard: str) -> dict[str, str]:
    """{misheard phrase: what you said} for the names and commands recognition got wrong in one reading.
    Only short, specific differences (a few words, never a whole sentence: that's a bad reading, not a
    pattern), each kept with a word of what surrounds it, so "to the dog" → "to the Dock" can never turn
    "walk the dog" into anything. Pure: unit-tested."""
    exp_orig = re.sub(r"^\s*hey\s+jarvis[,!.]?\s*", "", expected or "", flags=re.IGNORECASE).rstrip(".?!")
    exp_tokens = re.findall(r"[A-Za-z0-9][A-Za-z0-9'-]*", exp_orig)
    e = [t.lower() for t in exp_tokens]
    h = _strip_wake(_words(heard))
    out: dict[str, str] = {}
    if not e or not h:
        return out
    sm = difflib.SequenceMatcher(None, e, h, autojunk=False)
    if sm.ratio() < 0.4:
        return out                                   # a different sentence altogether: nothing to learn
    ops = sm.get_opcodes()
    for n, (op, i1, i2, j1, j2) in enumerate(ops):
        if op != "replace":
            continue
        want, got = exp_tokens[i1:i2], h[j1:j2]
        if not (1 <= len(want) <= 3 and 1 <= len(got) <= 4):
            continue
        if all(w.lower() in _COMMON for w in want):
            continue
        if _same(" ".join(w.lower() for w in want), " ".join(got)):
            continue                                 # only punctuation or spelling differs (full-screen, minimize)
        before = ops[n - 1] if n > 0 else None
        after = ops[n + 1] if n + 1 < len(ops) else None
        k = 2 if len(got) == 1 else 1                # a lone misheard word needs more around it to be sure
        if before and before[0] == "equal" and before[2] - before[1] >= 1:
            ctx = exp_tokens[max(before[1], i1 - k):i1]
            wrong, right = " ".join([c.lower() for c in ctx] + got), " ".join(ctx + want)
        elif after and after[0] == "equal" and after[2] - after[1] >= 1:
            ctx = exp_tokens[i2:min(after[2], i2 + k)]
            wrong, right = " ".join(got + [c.lower() for c in ctx]), " ".join(want + ctx)
        else:
            continue                                 # nothing around it to anchor on: too risky to learn
        out[wrong] = right
    return out


def merge(known: dict[str, str], new: dict[str, str]) -> dict[str, str]:
    out = dict(known or {})
    for k, v in (new or {}).items():
        if k and v and k != v.lower():
            out[k] = v
    return dict(list(out.items())[-60:])            # the latest sixty: old ones fall away


def apply(text: str, fixes: dict[str, str] | None) -> str:
    """Your learned corrections, applied to what was heard (whole words only)."""
    out = text or ""
    for wrong, right in sorted((fixes or {}).items(), key=lambda kv: -len(kv[0])):
        out = re.sub(rf"(?<![\w']){re.escape(wrong)}(?![\w'])", right, out, flags=re.IGNORECASE)
    return out

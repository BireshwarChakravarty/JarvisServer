"""JARVIS's built-in abilities. Each function becomes a Claude tool."""
from __future__ import annotations

import asyncio
import datetime as dt
import shlex
import subprocess
from pathlib import Path

from jarvis.mac import pim
from jarvis.mac import system as mac
from jarvis.tools.registry import ImageResult, registry

tool = registry.tool

S = {"type": "string"}
I = {"type": "integer"}
B = {"type": "boolean"}


def _p(desc: str, base: dict | None = None, **extra) -> dict:
    return {**(base or S), "description": desc, **extra}


def _parse_when(value: str, now: dt.datetime | None = None) -> dt.datetime:
    """A time as the brain may write it: ISO 8601 ("2026-12-31T19:30"), or a clock time today ("19:30",
    "7:30 pm", "7pm"; tomorrow if that's already past), optionally after "today" / "tomorrow"."""
    import re as _re

    text = (value or "").strip()
    try:
        when = dt.datetime.fromisoformat(text.replace("Z", "+00:00"))
        return when.astimezone() if when.tzinfo is None else when    # local time unless it says otherwise
    except ValueError:
        pass
    now = now or dt.datetime.now().astimezone()
    m = _re.fullmatch(r"(?:(today|tomorrow)\s+(?:at\s+)?)?(\d{1,2})(?:[:.](\d{2}))?(?::(\d{2}))?\s*([ap]\.?m\.?)?",
                      text.lower())
    if not m or (m.group(3) is None and m.group(5) is None):
        err = ValueError(f"I couldn't read {value!r} as a time: use 19:30, 7:30 pm, or a full date and time.")
        err.expected = True
        raise err
    day, h, mi, sec, ap = m.group(1), int(m.group(2)), int(m.group(3) or 0), int(m.group(4) or 0), m.group(5)
    if ap:
        h = h % 12 + (12 if ap.startswith("p") else 0)
    if not (0 <= h <= 23 and 0 <= mi <= 59):
        err = ValueError(f"{value!r} isn't a valid time of day.")
        err.expected = True
        raise err
    when = now.replace(hour=h, minute=mi, second=sec, microsecond=0)
    if day == "tomorrow" or (day is None and when <= now):
        when += dt.timedelta(days=1)
    return when


# ═══════════════════════════════ apps & web ══════════════════════════════════
@tool("Open (launch or bring to front) a Mac application by name, e.g. 'Safari', 'Visual Studio Code', 'Spotify'. "
      "Names the user uses for an app count too (\"Netflix\" may be the app called NFM): if it isn't found, ask which "
      "app they mean and remember it with app_name.",
      {"name": _p("Application name, as the user said it")}, ["name"], category="apps")
def open_application(ctx, name: str):
    from jarvis.mac import apps

    app, maybe = apps.find(name, ctx.cfg, ctx.memory)
    if app is None:
        err = LookupError(f"No app called {name!r}" + (f". Closest: {', '.join(maybe[:5])}" if maybe else "") +
                          ". Ask which app they mean, then remember it with app_name.")
        err.expected = True
        raise err
    subprocess.run(["open", app["path"]], capture_output=True, timeout=20)
    out = {"did": f"opened {app['name']}" + (f" (for “{name}”)" if apps._norm(name) != apps._norm(app["name"]) else "")}
    try:
        from jarvis.mac import windows

        import time as _t

        for _ in range(20):                       # what's showing now, once it's up
            _t.sleep(0.15)
            if mac.frontmost_app(fallback=False) == app["name"]:
                break
        pid, nm = windows.target(app["name"], ctx.cfg, ctx.memory)
        out.update(windows.state(pid, nm))
    except Exception:
        pass
    return out


@tool("Remember (or forget, or list) what the user calls an app: e.g. 'Netflix' is the app NFM. After that, "
      "opening, finding and window actions understand the name.",
      {"action": _p("remember, forget or list", enum=["remember", "forget", "list"]),
       "name": _p("What the user calls it, e.g. Netflix"), "app": _p("The app's real name, e.g. NFM")},
      ["action"], category="apps")
def app_name(ctx, action: str, name: str = "", app: str = ""):
    from jarvis.mac import apps

    if action == "list":
        return {k: v for k, v in (ctx.memory.get("app_aliases", {}) or {}).items()} or "No names taught yet."
    if action == "forget":
        return apps.forget(ctx.memory, name)
    if not name or not app:
        return "Say what they call it and which app it is."
    real, _ = apps.match(app, apps.installed())
    return apps.remember(ctx.memory, name, real["name"] if real else app)


@tool("Quit a running Mac application.", {"name": _p("Application name")}, ["name"], category="apps")
def quit_application(ctx, name: str):
    return mac.quit_app(name)


@tool("Hide every app's windows except JARVIS (like ⌥⌘H from everywhere). Nothing is closed.", category="apps")
def hide_other_apps(ctx):
    mac.osascript('tell application "System Events" to set visible of (every process whose visible is true '
                  'and name is not "JARVIS") to false')
    return "Other apps hidden."


@tool("List the applications currently running, plus which one is frontmost.", category="apps")
def list_running_apps(ctx):
    return {"running": mac.running_apps(), "frontmost": mac.frontmost_app()}


@tool("Open a URL in the default browser, or any URI scheme (spotify:, maps:, x-apple.systempreferences: …).",
      {"url": _p("Full URL or URI")}, ["url"], category="apps")
def open_url(ctx, url: str):
    if "://" not in url and ":" not in url.split("/")[0]:
        url = "https://" + url
    return mac.open_target(url)


# ═══════════════════════════════ system ══════════════════════════════════════
@tool("Get a status report on the Mac: battery, CPU, memory, disk, network, uptime, volume, frontmost app.",
      category="system")
def system_status(ctx):
    import psutil

    vm = psutil.virtual_memory()
    du = psutil.disk_usage(str(Path.home()))
    boot = dt.datetime.fromtimestamp(psutil.boot_time())
    info = {
        "battery": {k: v for k, v in mac.battery().items() if k != "raw"},
        "cpu_percent": psutil.cpu_percent(interval=0.4),
        "memory_percent": vm.percent,
        "memory_used_gb": round(vm.used / 1e9, 1),
        "memory_total_gb": round(vm.total / 1e9, 1),
        "disk_free_gb": round(du.free / 1e9, 1),
        "disk_percent": du.percent,
        "uptime": str(dt.datetime.now() - boot).split(".")[0],
        "wifi": mac.wifi_name(),
        "machine": mac.system_profile(),
    }
    if mac.IS_MAC:
        try:
            info["volume"] = mac.get_volume()
            info["frontmost_app"] = mac.frontmost_app()
        except Exception:
            pass
    top = sorted(psutil.process_iter(["name", "cpu_percent", "memory_percent"]),
                 key=lambda p: p.info.get("memory_percent") or 0, reverse=True)[:5]
    info["top_memory_processes"] = [p.info["name"] for p in top]
    return info


@tool("Set the Mac's output volume (0-100).", {"level": _p("Volume percent", I)}, ["level"], category="system")
def set_volume(ctx, level: int):
    return mac.set_volume(level)


@tool("Mute or unmute the Mac's audio output.", {"muted": _p("true to mute", B)}, ["muted"], category="system")
def mute(ctx, muted: bool):
    return mac.set_mute(muted)


@tool("Set display brightness (0-100).", {"level": _p("Brightness percent", I)}, ["level"], category="system")
def set_brightness(ctx, level: int):
    return mac.set_brightness(level)


@tool("Perform a system action on the Mac.",
      {"action": _p("Which action", enum=["lock_screen", "sleep_display", "sleep", "dark_mode_on",
                                         "dark_mode_off", "toggle_dark_mode", "empty_trash"])},
      ["action"], category="system")
async def system_action(ctx, action: str):
    if action == "empty_trash" and ctx.confirm and not await ctx.confirm("permanently empty the bin",
                                                                          kind="system:empty-trash"):
        return "Cancelled."
    fn = {
        "lock_screen": mac.lock_screen,
        "sleep_display": mac.sleep_display,
        "sleep": mac.sleep_system,
        "dark_mode_on": lambda: mac.toggle_dark_mode(True),
        "dark_mode_off": lambda: mac.toggle_dark_mode(False),
        "toggle_dark_mode": lambda: mac.toggle_dark_mode(None),
        "empty_trash": lambda: mac.osascript('tell application "Finder" to empty trash') or "Trash emptied.",
    }[action]
    return await asyncio.to_thread(fn)


@tool("Show a macOS notification banner.", {"title": _p("Title"), "message": _p("Body text")},
      ["title", "message"], category="system")
def show_notification(ctx, title: str, message: str):
    return mac.notify(title, message)


@tool("Read or write the clipboard.",
      {"action": _p("get or set", enum=["get", "set"]), "text": _p("Text to copy when action is set")},
      ["action"], category="system")
def clipboard(ctx, action: str, text: str = ""):
    return mac.get_clipboard() if action == "get" else mac.set_clipboard(text)


@tool("Type text into whatever app is in front, as if on the keyboard (e.g. dictation into a document).",
      {"text": _p("Text to type")}, ["text"], category="system")
def type_text(ctx, text: str):
    return mac.type_text(text)


@tool("Take a screenshot of the user's screen so you can see it. Use for 'what's on my screen', "
      "'read this error', 'summarise this page'.", category="vision")
def look_at_screen(ctx):
    import io

    path = mac.screenshot()
    data = path.read_bytes()
    path.unlink(missing_ok=True)
    try:  # downscale big Retina captures to keep the request lean
        from PIL import Image

        img = Image.open(io.BytesIO(data))
        img.thumbnail((1600, 1600))
        buf = io.BytesIO()
        img.convert("RGB").save(buf, "JPEG", quality=80)
        return ImageResult(buf.getvalue(), "image/jpeg", "Screenshot of the user's screen.")
    except Exception:
        return ImageResult(data, "image/png", "Screenshot of the user's screen.")


# ═══════════════════════════ shortcuts & scripting ═══════════════════════════
@tool("Run a macOS Shortcut by name. Shortcuts control HomeKit (lights, scenes, thermostats), Focus modes, "
      "and almost any app. Use list_shortcuts first if unsure of the exact name.",
      {"name": _p("Exact Shortcut name"), "input": _p("Optional text input")}, ["name"], category="home")
def run_shortcut(ctx, name: str, input: str = ""):
    return mac.run_shortcut(name, input or None)


@tool("List the user's macOS Shortcuts (their names).", category="home")
def list_shortcuts(ctx):
    names = mac.list_shortcuts()
    return {"count": len(names), "shortcuts": names[:150]}


def _ask_applescript(args: dict):
    from jarvis.core import safety

    return safety.applescript(args.get("script", ""))


def _ask_shell(args: dict):
    from jarvis.core import safety

    return safety.shell(args.get("command", ""))


@tool("Run an AppleScript to automate any scriptable Mac app when no other tool fits. Returns its result. "
      "Routine scripts (windows, scrolling, playback, reading) run straight away; ones that delete, send, buy, "
      "restart or need administrator rights are confirmed with the user first, automatically.",
      {"script": _p("AppleScript source")}, ["script"], confirm=_ask_applescript, category="scripting")
def run_applescript(ctx, script: str):
    return mac.osascript(script, timeout=60) or "Done."


@tool("Run a shell command in the user's home directory (zsh). Returns stdout/stderr. Use for developer tasks "
      "like git status, brew, disk usage, or making files and documents. Routine commands run straight away; "
      "ones that delete, install, push, kill or need administrator rights are confirmed first, automatically.",
      {"command": _p("The command line"), "timeout": _p("Seconds before giving up (default 60)", I)},
      ["command"], confirm=_ask_shell, category="scripting")
def run_shell(ctx, command: str, timeout: int = 60):
    if not ctx.cfg.get("safety.allow_shell", True):
        raise PermissionError("Shell access is disabled in the config (safety.allow_shell).")
    allow = ctx.cfg.get("safety.shell_allowlist", []) or []
    if allow:
        first = shlex.split(command)[0] if command.strip() else ""
        if first not in allow:
            raise PermissionError(f"{first!r} is not in safety.shell_allowlist.")
    shell = "/bin/zsh" if Path("/bin/zsh").exists() else "/bin/sh"
    proc = subprocess.run([shell, "-lc", command], capture_output=True, text=True,
                          timeout=min(int(timeout), 600), cwd=str(Path.home()))
    out = (proc.stdout + ("\n[stderr]\n" + proc.stderr if proc.stderr.strip() else "")).strip()
    return {"exit_code": proc.returncode, "output": out[-6000:] or "(no output)"}


# ═══════════════════════════════ files ═══════════════════════════════════════
@tool("Search the Mac for files by name with Spotlight.",
      {"query": _p("Words in the file name"), "limit": _p("Max results (default 10)", I)},
      ["query"], category="files")
def find_files(ctx, query: str, limit: int = 10):
    paths = mac.spotlight(query, limit=limit)
    home = str(Path.home())
    return [p.replace(home, "~") for p in paths] or f"No files matching {query!r}."


@tool("Read a text file from the user's home folder (first ~20k characters).",
      {"path": _p("Path, ~ allowed")}, ["path"], category="files")
def read_text_file(ctx, path: str):
    target = Path(path).expanduser().resolve()
    home = Path.home().resolve()
    if not target.is_relative_to(home):
        raise PermissionError("I only read files inside your home folder.")
    if target.stat().st_size > 5_000_000:
        raise ValueError("That file is too large to read aloud sensibly.")
    return target.read_text(errors="replace")[:20000]


@tool("Reveal a file or folder in Finder, or open it with its default app.",
      {"path": _p("Path, ~ allowed"), "reveal": _p("true = select in Finder; false = open it", B)},
      ["path"], category="files")
def open_path(ctx, path: str, reveal: bool = False):
    target = str(Path(path).expanduser())
    mac.require_mac()
    subprocess.run(["open", "-R", target] if reveal else ["open", target], check=True)
    return f"{'Revealed' if reveal else 'Opened'} {path}."


# ═══════════════════════════════ media ═══════════════════════════════════════
@tool("Control music playback in Music or Spotify (whichever is running).",
      {"action": _p("Action", enum=["play", "pause", "toggle", "next", "previous", "now_playing"]),
       "app": _p("Force 'Music' or 'Spotify'", enum=["Music", "Spotify"])},
      ["action"], category="media")
def media_control(ctx, action: str, app: str | None = None):
    return pim.media(action, app)


@tool("Play a song, artist, album or playlist by name.",
      {"query": _p("What to play"), "app": _p("Force 'Music' or 'Spotify'", enum=["Music", "Spotify"])},
      ["query"], category="media")
def play_music(ctx, query: str, app: str | None = None):
    return pim.play_music(query, app)


# ═══════════════════════════════ calendar & reminders ════════════════════════
@tool("Get calendar events. Defaults to the rest of today.",
      {"start": _p("ISO 8601 start datetime (local time). Omit for now."),
       "days": _p("How many days to cover (default 1)", I)},
      category="calendar")
def get_calendar(ctx, start: str = "", days: int = 1):
    now = dt.datetime.now().astimezone()
    begin = _parse_when(start) if start else now
    end = (begin + dt.timedelta(days=days)).replace(hour=0, minute=0, second=0) if days >= 1 else begin
    if days == 1 and not start:
        end = now.replace(hour=23, minute=59, second=59)
    events = pim.events_between(begin, end)
    return events or "No events in that window."


@tool("Create a calendar event.",
      {"title": _p("Event title"), "start": _p("ISO 8601 start datetime, local time"),
       "end": _p("ISO 8601 end datetime (optional)"),
       "duration_minutes": _p("Used when end is omitted (default 30)", I),
       "location": _p("Location"), "notes": _p("Notes"), "calendar": _p("Calendar name")},
      ["title", "start"], category="calendar")
def create_calendar_event(ctx, title: str, start: str, end: str = "", duration_minutes: int = 30,
                          location: str = "", notes: str = "", calendar: str = ""):
    s = _parse_when(start)
    e = _parse_when(end) if end else s + dt.timedelta(minutes=duration_minutes)
    return pim.create_event(title, s, e, location, notes, calendar or None)


@tool("List incomplete reminders (to-dos), optionally only those due before a time.",
      {"due_before": _p("ISO 8601 datetime")}, category="calendar")
def get_reminders(ctx, due_before: str = ""):
    items = pim.reminders(_parse_when(due_before) if due_before else None)
    return items or "No outstanding reminders."


@tool("Create a reminder in Apple Reminders (syncs to iPhone). Use for anything the user wants to remember "
      "beyond this session.",
      {"title": _p("What to remember"), "due": _p("ISO 8601 due datetime, local time"),
       "notes": _p("Notes"), "list": _p("Reminders list name")},
      ["title"], category="calendar")
def create_reminder(ctx, title: str, due: str = "", notes: str = "", list: str = ""):
    return pim.create_reminder(title, _parse_when(due) if due else None, notes, list or None)


# ═══════════════════════════════ communication ═══════════════════════════════
@tool("Send an iMessage/SMS via the Messages app. Recipient can be a contact name, phone number or email.",
      {"recipient": _p("Contact name, phone or email"), "text": _p("Message text")},
      ["recipient", "text"], confirm=True,
      confirm_message=lambda a: f"send {a.get('recipient')} the message: {a.get('text')}",
      category="communication")
def send_message(ctx, recipient: str, text: str):
    return pim.send_imessage(recipient, text)


@tool("Look up a contact's phone number and email.", {"name": _p("Name")}, ["name"], category="communication")
def find_contact(ctx, name: str):
    return pim.find_contact(name) or f"No contact matching {name}."


@tool("Save a note in Apple Notes.", {"title": _p("Title"), "body": _p("Note text")}, ["title", "body"],
      category="communication")
def create_note(ctx, title: str, body: str):
    return pim.create_note(title, body)


# ═══════════════════════════════ information ═════════════════════════════════
@tool("Current weather and forecast. Defaults to the user's home city.",
      {"location": _p("City name (optional)")}, category="info")
def get_weather(ctx, location: str = ""):
    from jarvis.integrations.weather import forecast

    cfg = ctx.cfg
    if location:
        return forecast(location, units=cfg.get("location.units", "metric"))
    return forecast(cfg.get("location.city"), cfg.get("location.latitude"), cfg.get("location.longitude"),
                    cfg.get("location.units", "metric"))


@tool("Top headlines from the user's news feeds. For specific or breaking news, prefer web_search.",
      {"limit": _p("How many (default 5)", I)}, category="info")
def get_news(ctx, limit: int = 5):
    from jarvis.integrations.news import headlines

    return headlines(ctx.cfg.get("greeting.news_feeds", []), limit=limit)


# ═══════════════════════════════ time ════════════════════════════════════════
@tool("Start a countdown timer. JARVIS announces it out loud when done.",
      {"seconds": _p("Duration in seconds", I), "label": _p("Optional label, e.g. 'pasta'")},
      ["seconds"], category="time")
def set_timer(ctx, seconds: int, label: str = ""):
    t = ctx.scheduler.add_timer(seconds, label)
    return f"Timer '{t['message']}' set."


@tool("Set a spoken alarm/reminder at a specific time today or later (JARVIS says it out loud). "
      "For reminders that should sync to the phone use create_reminder.",
      {"time": _p("When: a clock time (19:30) or an ISO 8601 date and time, local"), "message": _p("What to say")},
      ["time", "message"], category="time")
def set_alarm(ctx, time: str, message: str):
    when = _parse_when(time)
    ctx.scheduler.add_alarm(when.timestamp(), message)
    from jarvis.voice import text as spoken
    return f"Alarm set for {when:%H:%M on %A}." if spoken.CLOCK_24H else f"Alarm set for {when:%-I:%M %p on %A}."


@tool("List active timers and alarms.", category="time")
def list_timers(ctx):
    return ctx.scheduler.list() or "No active timers."


@tool("Cancel timers/alarms. With no label, cancels all.", {"label": _p("Label text to match")}, category="time")
def cancel_timer(ctx, label: str = ""):
    n = ctx.scheduler.cancel(label=label or None)
    return f"Cancelled {n} timer{'s' if n != 1 else ''}."


# ═══════════════════════════════ memory ══════════════════════════════════════
@tool("Save a lasting fact or preference about the user to long-term memory.",
      {"fact": _p("The fact, phrased in third person, e.g. 'Takes coffee black'"),
       "category": _p("e.g. preference, person, work, health, home")},
      ["fact"], category="memory")
def remember(ctx, fact: str, category: str = "general"):
    fid = ctx.memory.remember(fact, category)
    return f"Saved (#{fid})."


@tool("Search long-term memory for facts about the user.", {"query": _p("What to look for")}, ["query"],
      category="memory")
def recall(ctx, query: str):
    return ctx.memory.recall(query) or "Nothing relevant in memory."


@tool("Delete facts from long-term memory that match some text.", {"matching": _p("Text to match")},
      ["matching"], category="memory")
def forget(ctx, matching: str):
    n = ctx.memory.forget(matching=matching)
    return f"Forgot {n} item{'s' if n != 1 else ''}."


# ═══════════════════════════════ vision ══════════════════════════════════════
@tool("Look through the Mac's camera. Use when the user asks what you can see, what they're holding, "
      "how they look, or to read something they hold up.",
      {"focus": _p("Optional note on what to pay attention to")}, category="vision")
async def look(ctx, focus: str = ""):
    cam = ctx.camera
    if cam is None or not cam.available:
        return "The camera isn't available right now."
    await asyncio.sleep(0.15)  # let auto-exposure settle on a fresh frame
    data = await asyncio.to_thread(cam.jpeg, 85, 1280)
    if not data:
        return "I couldn't get a frame from the camera."
    caption = "Live camera frame (mirrored, selfie view)."
    if ctx.faces is not None:
        names = [f.name or "unknown person" for f in ctx.faces.snapshot()]
        if names:
            caption += f" Face recognition: {', '.join(names)}."
    return ImageResult(data, "image/jpeg", caption)


@tool("Who is in front of the Mac right now, according to face recognition.", category="vision")
def who_is_here(ctx):
    if ctx.faces is None or not ctx.faces.available:
        return "Face recognition isn't running."
    faces = ctx.faces.snapshot()
    if not faces:
        return "Nobody is in view."
    return [{"name": f.name or "unknown", "confidence": round(f.similarity, 2)} for f in faces]


@tool("Learn a new person's face (they should look at the camera for a few seconds).",
      {"name": _p("Their name")}, ["name"], category="vision")
async def learn_face(ctx, name: str):
    cam, faces = ctx.camera, ctx.faces
    if cam is None or not cam.available or faces is None or not faces.available:
        return "The camera or face engine isn't available."
    frames = []
    for _ in range(15):
        f = cam.latest()
        if f is not None:
            frames.append(f)
        await asyncio.sleep(0.2)
    n = await asyncio.to_thread(faces.enroll, name, frames)
    return f"Learned {name} from {n} samples." if n else "I couldn't get a clear view of a single face."


# ═══════════════════════════════ protocols ═══════════════════════════════════
@tool("Run a named protocol (a user-defined routine), e.g. 'work mode', 'party mode', 'good night'.",
      {"name": _p("Protocol name or alias")}, ["name"], category="protocols")
async def run_protocol(ctx, name: str):
    return await ctx.protocols.run(name, registry, ctx)


@tool("List the user's protocols (routines).", category="protocols")
def list_protocols(ctx):
    ctx.protocols.reload()
    return ctx.protocols.list()


# ═══════════════════════════════ email ═══════════════════════════════════════
@tool("Check the user's email (Mailspring, every account) and find what needs their attention. Returns "
      "candidate unread messages, best first, already scored on this Mac. Pick AT MOST the requested number "
      "(default 3) that genuinely need the user: a real person waiting on them, a deadline, a payment, an "
      "approval, a question, something time-sensitive. Skip newsletters, promotions, receipts and automated "
      "notices. For each one say who it's from, what it's about in a few words, and the next step you suggest. "
      "If nothing needs them, say so plainly. Never read message ids aloud.",
      {"top": _p("How many to pick (default 3)", I), "days": _p("How far back to look, in days (default 3)", I)},
      category="communication")
def check_email(ctx, top: int = 3, days: int = 3):
    from jarvis.mac import mailspring

    got = mailspring.unread(days=max(1, min(int(days or 3), 14)))
    if isinstance(got, str):
        return got
    if not got:
        return f"No unread email in the last {days} days."
    keep = got[:10]
    return {"pick_at_most": max(1, min(int(top or 3), 5)), "unread_total": len(got),
            "candidates": [{k: m[k] for k in ("id", "from", "address", "subject", "received", "flagged",
                                              "mailing_list", "excerpt", "score")} for m in keep]}


@tool("Read one email in full (use the id from check_email), e.g. when the user says 'read me the second one'.",
      {"id": _p("Message id from check_email")}, ["id"], category="communication")
def read_email(ctx, id: str):
    from jarvis.mac import mailspring

    m = mailspring.read(id)
    return m or "I couldn't find that email any more."


@tool("Open Mailspring on screen to show an email (use the id from check_email).",
      {"id": _p("Message id from check_email")}, ["id"], category="communication")
def open_email(ctx, id: str):
    from jarvis.mac import mailspring

    return mailspring.open_message(id)


# ═══════════════════════════════ WhatsApp ════════════════════════════════════
@tool("Check WhatsApp: chats with unread messages (people first, then groups), with what was said. Summarise "
      "who's waiting on the user and what they want, briefly; mention groups only if something needs them. "
      "Never read phone numbers aloud.",
      {"chats": _p("How many chats at most (default 6)", I)}, category="communication")
def check_whatsapp(ctx, chats: int = 6):
    from jarvis.mac import whatsapp

    try:
        got = whatsapp.report(max(1, min(int(chats or 6), 15)), badge=whatsapp.dock_badge())
    except whatsapp.WhatsAppError as exc:
        return str(exc)
    if not got["chats"] and not got.get("note"):
        return {"result": "No unread WhatsApp messages.", "data": got["data"]}
    return got


@tool("Read the latest messages in one WhatsApp chat (a person or a group, by name), both sides, e.g. "
      "'what did Priya say?' or 'catch me up on the family group'.",
      {"chat": _p("Person or group name"), "limit": _p("How many messages (default 12)", I)}, ["chat"],
      category="communication")
def read_whatsapp(ctx, chat: str, limit: int = 12):
    from jarvis.mac import whatsapp

    try:
        got = whatsapp.recent(chat, max(1, min(int(limit or 12), 40)))
    except whatsapp.WhatsAppError as exc:
        return str(exc)
    return got or f"I couldn't find a WhatsApp chat with {chat}."


@tool("Send a WhatsApp message to one person through the WhatsApp app (by name from their chats or contacts, "
      "or a number with country code). Groups aren't supported. Read the message back before sending.",
      {"recipient": _p("Person's name or phone number with country code"), "text": _p("Message text")},
      ["recipient", "text"], confirm=True,
      confirm_message=lambda a: f"send {a.get('recipient')} this on WhatsApp: {a.get('text')}",
      category="communication")
def send_whatsapp(ctx, recipient: str, text: str):
    from jarvis.mac import whatsapp

    return whatsapp.send(recipient, text)


# ═══════════════════════════════ on-screen guidance ══════════════════════════
@tool("Find buttons, menus, fields, tabs or text on screen in the frontmost app (then anywhere on screen), "
      "to point at them. Returns the best matches with an id, label, kind and where they are (menu bar, "
      "window, menu, toolbar). Use when the user asks how to do something on their Mac or where something is.",
      {"query": _p("What to look for, in the app's own words when you know them, e.g. 'AutoSum', 'Format', "
                   "'Share', 'Export as PDF'")}, ["query"], category="guide")
async def find_on_screen(ctx, query: str):
    g = getattr(ctx.orchestrator, "guide", None)
    if g is None:
        return "On-screen guidance isn't available."
    hits = await g.find(_named(ctx, query))
    if not hits:
        return {"matches": [], "advice": "Nothing like that is on screen. It may be inside a menu that isn't open "
                                         "yet (point at the menu first), in another app, or need the window open."}
    return {"matches": hits}


@tool("Show the user where to click: a light flies to the item, circles it and shows a caption; your `say` "
      "line is spoken as it arrives. Waits until they click it (or about a minute) and reports back. Guide one "
      "step per call; after a click that opens a menu or window, call find_on_screen again for the next step. "
      "Pass the same `task` for every step of a walkthrough so it's remembered: the first time it's shown in "
      "full, then only as a hint, and after a few times they'll know it.",
      {"target": _p("An id from find_on_screen (best), or a short description of the item"),
       "say": _p("One short spoken sentence: what to click and why. Not read aloud in hint mode."),
       "task": _p("What they're trying to do, the same for every step, e.g. 'total a column in Numbers'"),
       "step": _p("This step's number", I), "total": _p("How many steps in all (your best estimate)", I),
       "style": _p("auto (default: full the first time, then hints), full or hint",
                   enum=["auto", "full", "hint"])},
      ["target", "say"], category="guide")
async def point_at(ctx, target: str, say: str, task: str = "", step: int = 1, total: int = 1, style: str = "auto"):
    g = getattr(ctx.orchestrator, "guide", None)
    if g is None:
        return "On-screen guidance isn't available."
    return await g.point(_named(ctx, target), say=say, task=task, step=max(1, int(step)), total=max(1, int(total), int(step)),
                         style=style)


# ═══════════════════════════════ doing it for them ═══════════════════════════
def _named(ctx, target: str) -> str:
    """The user's names for apps, made real: "Netflix in the Dock" → "NFM in the Dock" (ids pass through)."""
    if not target or ":" in target and target.split(":")[0] in ("ax", "text"):
        return target
    from jarvis.mac import apps

    return apps.expand(target, ctx.cfg, ctx.memory)


def _confirmer(ctx):
    return ctx.confirm if (getattr(ctx, "confirm", None) is not None and ctx.require_confirmation) else None


@tool("Click something on screen yourself (do it for them, rather than showing them how). Use an id from "
      "find_on_screen (best) or a short description. Brings the right app to the front, shows the ring on the "
      "item for a moment, then clicks. Clicks on Send / Delete / Buy / Pay and similar are confirmed with the "
      "user first, automatically. One click per call: look again with find_on_screen before the next step.",
      {"target": _p("An id from find_on_screen, or a short description of the item"),
       "double": _p("Double-click (to open a file or select a word)", B)},
      ["target"], category="guide")
async def click_on_screen(ctx, target: str, double: bool = False):
    g = getattr(ctx.orchestrator, "guide", None)
    if g is None:
        return "Acting on screen isn't available."
    return await g.act(_named(ctx, target), "click", double=bool(double), confirm=_confirmer(ctx))


@tool("Click into a text field on screen and type into it yourself (a search box, a form field, a document). "
      "Set submit to press Return afterwards (in a chat, mail or comment box the user is asked first, since that "
      "sends it; a search box or form just goes).",
      {"target": _p("An id from find_on_screen, or a short description of the field"),
       "text": _p("What to type"), "submit": _p("Press Return after typing", B)},
      ["target", "text"], category="guide")
async def type_on_screen(ctx, target: str, text: str, submit: bool = False):
    g = getattr(ctx.orchestrator, "guide", None)
    if g is None:
        return "Acting on screen isn't available."
    return await g.act(_named(ctx, target), "type", text=text, submit=bool(submit), confirm=_confirmer(ctx))


@tool("Press a key or shortcut in the app in front, e.g. 'cmd+n', 'cmd+shift+t', 'return', 'escape', 'tab', "
      "'down'. For keyboard-driven steps (new tab, save, close a dialog, move through a list).",
      {"keys": _p("The key or shortcut, e.g. cmd+t")}, ["keys"], category="guide")
async def press_keys(ctx, keys: str):
    from jarvis.mac import control

    try:
        control.parse_keys(keys)
    except ValueError as exc:
        return f"I don't know that key: {exc}."
    confirm = _confirmer(ctx)
    if control.risky_keys(keys) and confirm is not None and not await confirm(f"press {keys}", kind="keys:delete"):
        return "The user said no. Don't retry."
    await asyncio.to_thread(control.press, keys)
    return f"Pressed {keys}."


# ── direct window actions: one call, checked, and they say what's on screen now ──────────────────
def _win(fn, ctx, *args, **kw):
    from jarvis.mac import windows

    return fn(*args, cfg=ctx.cfg, memory=ctx.memory, **kw)


@tool("Minimise an app's front window to the Dock (the app in front if none is named). Faster and surer than "
      "clicking the yellow button. Says what's on screen afterwards.",
      {"app": _p("App name, as the user said it (optional)")}, category="windows")
def minimize_window(ctx, app: str = ""):
    from jarvis.mac import windows

    return _win(windows.minimize, ctx, app)


@tool("Bring an app's minimised windows back from the Dock and put the app in front.",
      {"app": _p("App name, as the user said it")}, ["app"], category="windows")
def restore_window(ctx, app: str):
    from jarvis.mac import windows

    return _win(windows.restore, ctx, app)


@tool("Close an app's front window (not the whole app; use quit_application for that). If the app asks to "
      "save, the window stays open and the result says so.",
      {"app": _p("App name, as the user said it (optional)")}, category="windows")
def close_window(ctx, app: str = ""):
    from jarvis.mac import windows

    return _win(windows.close, ctx, app)


@tool("Make an app's window full screen, or take it out of full screen. For a video on a web page, use "
      "play_youtube with full_screen, or press_keys 'f' with the video in front.",
      {"app": _p("App name (optional)"), "on": _p("true = full screen (default), false = back to a window", B)},
      category="windows")
def full_screen(ctx, app: str = "", on: bool = True):
    from jarvis.mac import windows

    return _win(windows.full_screen, ctx, app, on=bool(on))


@tool("Scroll a named app's window (its chat, page or list) up or down, without the pointer having to be over "
      "it. Says how far down it is afterwards.",
      {"app": _p("App name (optional: the app in front)"),
       "direction": _p("up, down, left or right", enum=["up", "down", "left", "right"]),
       "amount": _p("How far, 1-50 lines (default 8)", I)}, ["direction"], category="windows")
def scroll_window(ctx, direction: str, app: str = "", amount: int = 8):
    from jarvis.mac import windows

    return _win(windows.scroll, ctx, app, direction=direction, amount=amount)


@tool("Dismiss the notification banners and alerts on screen (e.g. a 'Login Item added' notice).",
      category="windows")
def dismiss_notifications(ctx):
    from jarvis.mac import windows

    return windows.dismiss_notifications()


@tool("Play a YouTube video: finds the best result for a search and opens it in the browser, full screen if "
      "asked. One step instead of searching and clicking thumbnails.",
      {"query": _p("What to search YouTube for"), "full_screen": _p("Make the video full screen", B)},
      ["query"], category="media")
async def play_youtube(ctx, query: str, full_screen: bool = False):
    from jarvis.core import youtube

    hit = await asyncio.to_thread(youtube.first_result, query)
    if hit is None:
        return f"YouTube found nothing for {query!r}."
    await asyncio.to_thread(mac.open_target, hit["url"])
    out = {"did": f"playing “{hit['title']}” on YouTube", "url": hit["url"]}
    if full_screen:
        from jarvis.mac import control

        await asyncio.sleep(4.0)                  # the page loads and the video starts
        await asyncio.to_thread(control.press, "f")
        out["did"] += ", full screen"
    return out


@tool("Scroll the window under the pointer (up, down, left or right) to reveal more before looking again. "
      "To scroll a particular app's window, use scroll_window.",
      {"direction": _p("up, down, left or right", enum=["up", "down", "left", "right"]),
       "amount": _p("How far, 1-50 lines (default 5)", I)}, ["direction"], category="guide")
async def scroll_screen(ctx, direction: str, amount: int = 5):
    from jarvis.mac import control

    await asyncio.to_thread(control.scroll, direction, amount)
    return f"Scrolled {direction}."


@tool("Check or forget a remembered walkthrough. 'check' says whether you've shown them this before and how "
      "often they've done it (so you can offer to let them try alone). 'forget' makes the next one full again.",
      {"action": _p("check or forget", enum=["check", "forget"]),
       "task": _p("The task, as you named it in point_at; empty with forget = forget them all")},
      ["action"], category="guide")
async def walkthrough_memory(ctx, action: str, task: str = ""):
    g = getattr(ctx.orchestrator, "guide", None)
    if g is None:
        return "On-screen guidance isn't available."
    return g.forget(task) if action == "forget" else g.known(task)


# ═══════════════════════════════ hand control ════════════════════════════════
@tool("Turn hand control on or off. Hand control covers every gesture: held poses (✋ stop, 👍/👎 yes/no, "
      "✌️ listen, 🤟 play/pause), swipes for tracks and pinch-and-drag for volume. It is off unless the user "
      "asks for it. The pointer (air mouse) is separate: use air_mouse.",
      {"on": _p("true to turn on, false to turn off", B)}, ["on"], category="self")
async def hand_control(ctx, on: bool):
    orch = ctx.orchestrator
    if orch is None:
        return "No orchestrator attached."
    return orch.set_hand_control(bool(on))


@tool("Start or stop the air mouse: the user drives the Mac's pointer with their index finger and pinches to "
      "click. It's a separate mode from hand control (which it switches on); while it runs, other gestures "
      "pause. It ends when they hold up a palm, take their hand away, or ask.",
      {"on": _p("true to start, false to stop", B)}, ["on"], category="self")
async def air_mouse(ctx, on: bool):
    orch = ctx.orchestrator
    if orch is None:
        return "No orchestrator attached."
    return orch.set_air_mouse(bool(on))


@tool("Learn the user's voice: 'learn' has them read eight short phrases (about a minute) and learns three things: "
      "their voice (so JARVIS answers only them and they can interrupt him by talking), the names and commands "
      "speech recognition mishears for them (corrected from then on), and how loudly they speak. 'forget' deletes "
      "it; 'status' says whether it's set up. Use for 'learn my voice', 'you keep mishearing me', 'only listen to "
      "me', 'forget my voice'.",
      {"action": _p("learn, forget or status", enum=["learn", "forget", "status"])}, ["action"], category="self")
async def voice_id(ctx, action: str):
    orch = ctx.orchestrator
    if orch is None or getattr(orch, "voice_id", None) is None:
        return "Voice ID isn't running."
    if action == "learn":
        return await orch.learn_voice()
    if action == "forget":
        return orch.forget_voice()
    v = orch.voice_id
    if not v.model.available:
        return "Voice ID's model is still downloading."
    fixes = ctx.memory.get("hearing_fixes", {}) or {}
    return (("I know your voice and answer only you." if v.profile.ready else
             "I haven't learned your voice yet. Say “learn my voice” to set it up.")
            + (f" I've learned {len(fixes)} correction{'s' if len(fixes) != 1 else ''} for how you say names." if fixes else ""))


@tool("Change JARVIS's look. Four themes restyle everything at once (the HUD, the core, the mini panel, Settings "
      "and the iPhone/iPad companion): 'arc' Arc Reactor (ice-blue on black, the original), 'dot' Dot Matrix "
      "(black, white and red LED dots), 'glass' Midnight Glass (frosted dark glass), 'stark' Ember (crimson and gold). "
      "All four are dark; there is no light theme. "
      "'list' says what there is. Use for 'switch to the dot matrix theme', 'change your look'.",
      {"theme": _p("arc, dot, glass, stark or list (a description like 'red and gold' works too)")}, ["theme"],
      category="self")
async def set_theme(ctx, theme: str):
    from jarvis.core import themes

    if (theme or "").strip().lower() in ("list", "options", "which", "what", ""):
        now = themes.current(ctx.cfg)
        return "Themes: " + "; ".join(f"{t['name']}{' (current)' if t['id'] == now else ''}: {t['blurb']}"
                                      for t in themes.listing())
    key = themes.normalize(theme)
    if key is None:
        return f"I don't have a theme called {theme!r}. There's Arc Reactor, Dot Matrix, Midnight Glass and Ember."
    themes.apply(ctx.cfg, key)
    return f"Switched to {themes.THEMES[key]['name']}."


@tool("Show times as 24-hour (13:05) or 12-hour (1:05 PM) everywhere JARVIS shows a time (HUD clock, agenda, "
      "mini panel, phone); 'auto' follows the Mac's own setting. Use for 'use 24 hour time', 'switch to a 12 hour clock'.",
      {"mode": _p("24, 12 or auto", enum=["24", "12", "auto"])}, ["mode"], category="self")
async def clock_format(ctx, mode: str):
    from jarvis.core import themes

    if mode not in ("24", "12", "auto"):
        return "Say 24-hour, 12-hour, or same as the Mac."
    shown = await asyncio.to_thread(themes.set_clock, ctx.cfg, mode)
    if mode == "auto":
        return "Following the Mac's clock setting" + (" (24-hour)." if shown else " (12-hour)." if shown is False else ".")
    return "24-hour time." if mode == "24" else "12-hour time."


@tool("Run JARVIS's own diagnostics: microphone, voice, hearing, wake word, brain, permissions, disk space and "
      "recent errors. Use for 'run diagnostics', 'are you all right?', 'system check', 'is everything working?'.",
      category="self")
async def diagnostics(ctx):
    from jarvis.core import health

    orch = ctx.orchestrator
    if orch is None:
        return "Diagnostics need the full JARVIS running."
    orch.health_results = await asyncio.to_thread(health.check, orch)
    return health.summary(orch.health_results)


@tool("Look back through past conversations with the user: what they asked and what you said, by topic "
      "and/or time ('yesterday', 'today', 'this morning', 'last week', 'Monday', '3 days ago'). Use for 'what did I "
      "ask you yesterday?', 'what did you say about the flight?', 'remind me what we talked about on Monday'.",
      {"about": _p("Words to look for (optional)"), "when": _p("When (optional): today, yesterday, last week, a day name…")},
      category="memory")
def past_conversations(ctx, about: str = "", when: str = ""):
    from jarvis.core import routines

    since, until, label = routines.period(when)
    turns = ctx.memory.conversations(about or "", since=since, until=until, limit=40)
    if not turns:
        return f"Nothing {('about ' + about + ' ') if about else ''}{label}."
    import datetime as _dt

    lines = [f"{_dt.datetime.fromtimestamp(t['ts']):%a %H:%M} {'you' if t['role'] == 'user' else 'JARVIS'}: "
             f"{t['text'][:220]}" for t in turns]
    return f"Conversations {label}:\n" + "\n".join(lines)


@tool("Update JARVIS to the latest version: downloads the newest verified build, installs it (keeping "
      "every permission) and restarts. JARVIS goes quiet for a minute or two. Only when the user asks.",
      category="self")
async def update_jarvis(ctx):
    from jarvis.app.updater import start_update

    await ctx.say("Updating now. I'll be back in a minute or two.")
    start_update(ctx.cfg.home)
    return "Update started; JARVIS will restart when it's installed."


# ═══════════════════════════════ self control ════════════════════════════════
@tool("Control JARVIS himself: 'standby' (stop listening until the wake word), 'mute_mic', 'unmute_mic', "
      "'new_conversation' (forget this conversation's context), 'quiet' (stop talking).",
      {"action": _p("Action", enum=["standby", "mute_mic", "unmute_mic", "new_conversation", "quiet"])},
      ["action"], category="self")
async def jarvis_control(ctx, action: str):
    orch = ctx.orchestrator
    if orch is None:
        return "No orchestrator attached."
    return await orch.control(action)

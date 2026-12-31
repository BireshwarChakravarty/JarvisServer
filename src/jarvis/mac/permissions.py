"""Check and request macOS privacy permissions natively (PyObjC), so onboarding can
show live status and trigger the real system prompts instead of sending you hunting
through System Settings.

Status values: "granted" | "denied" | "not_determined" | "restricted" | "unknown" | "unavailable"
"""
from __future__ import annotations

import logging
import subprocess
import sys
import threading

log = logging.getLogger("jarvis.permissions")

SETTINGS_PANES = {
    "microphone": "Privacy_Microphone",
    "camera": "Privacy_Camera",
    "calendar": "Privacy_Calendars",
    "reminders": "Privacy_Reminders",
    "contacts": "Privacy_Contacts",
    "automation": "Privacy_Automation",
    "accessibility": "Privacy_Accessibility",
    "screen": "Privacy_ScreenCapture",
    "full_disk": "Privacy_AllFiles",
    "notifications": "Notifications",
}
# Apps JARVIS drives with Apple Events: each asks "Allow JARVIS to control …?" once. Setup asks for all of
# them in one go (opening each briefly, hidden, if it isn't running) so none interrupts later.
AUTOMATION_TARGETS = [("com.apple.systemevents", "System Events"), ("com.apple.finder", "Finder"),
                      ("com.apple.Music", "Music"), ("com.apple.MobileSMS", "Messages"), ("com.apple.Notes", "Notes"),
                      ("com.apple.mail", "Mail"), ("com.apple.Safari", "Safari"), ("com.google.Chrome", "Google Chrome"),
                      ("com.spotify.client", "Spotify"), ("com.apple.shortcuts.events", "Shortcuts Events")]

CATALOG = [
    {"key": "microphone", "title": "Microphone", "why": "Hear “Hey Jarvis” and your voice", "required": True},
    {"key": "camera", "title": "Camera", "why": "Recognise you, read gestures, “what am I holding?”", "required": False},
    {"key": "calendar", "title": "Calendars", "why": "Your agenda, briefings and new events", "required": False},
    {"key": "reminders", "title": "Reminders", "why": "Create and read reminders", "required": False},
    {"key": "contacts", "title": "Contacts", "why": "Message people by name", "required": False},
    {"key": "automation", "title": "App control", "why": "Control Music, Messages and Finder, and read your email", "required": False},
    {"key": "screen", "title": "Screen recording", "why": "“What's on my screen?”", "required": False},
    {"key": "accessibility", "title": "Accessibility", "why": "Hold ⌥ to talk, type text for you", "required": False},
    {"key": "full_disk", "title": "Full Disk Access", "why": "Read your WhatsApp chats (only if you use WhatsApp)",
     "required": False},
    {"key": "notifications", "title": "Notifications", "why": "Timers, reminders and notices when you're elsewhere",
     "required": False},
]

IS_MAC = sys.platform == "darwin"


def _wait(register, seconds: float = 300) -> bool:
    """Call register(callback) and block until the system calls back (granted?), at most `seconds`."""
    done = threading.Event()
    box = {"ok": False}

    def cb(granted, *rest):
        box["ok"] = bool(granted)
        done.set()

    register(cb)
    done.wait(seconds)
    return box["ok"]


# ── individual permissions ────────────────────────────────────────────────
def _av(media: str) -> str:
    import AVFoundation as AV

    mt = AV.AVMediaTypeAudio if media == "audio" else AV.AVMediaTypeVideo
    return {0: "not_determined", 1: "restricted", 2: "denied", 3: "granted"}.get(
        int(AV.AVCaptureDevice.authorizationStatusForMediaType_(mt)), "unknown")


def _av_request(media: str) -> bool:
    import AVFoundation as AV

    mt = AV.AVMediaTypeAudio if media == "audio" else AV.AVMediaTypeVideo
    return _wait(lambda cb: AV.AVCaptureDevice.requestAccessForMediaType_completionHandler_(mt, cb))


def _ek(entity: str) -> str:
    import EventKit as EK

    et = EK.EKEntityTypeEvent if entity == "event" else EK.EKEntityTypeReminder
    # 0 notDetermined, 1 restricted, 2 denied, 3 fullAccess (authorized), 4 writeOnly
    return {0: "not_determined", 1: "restricted", 2: "denied", 3: "granted", 4: "granted"}.get(
        int(EK.EKEventStore.authorizationStatusForEntityType_(et)), "unknown")


def _ek_request(entity: str) -> bool:
    import EventKit as EK

    store = EK.EKEventStore.alloc().init()
    if entity == "event":
        if hasattr(store, "requestFullAccessToEventsWithCompletion_"):
            return _wait(store.requestFullAccessToEventsWithCompletion_)
        return _wait(lambda cb: store.requestAccessToEntityType_completion_(EK.EKEntityTypeEvent, cb))
    if hasattr(store, "requestFullAccessToRemindersWithCompletion_"):
        return _wait(store.requestFullAccessToRemindersWithCompletion_)
    return _wait(lambda cb: store.requestAccessToEntityType_completion_(EK.EKEntityTypeReminder, cb))


def _contacts() -> str:
    import Contacts as CN

    return {0: "not_determined", 1: "restricted", 2: "denied", 3: "granted", 4: "granted"}.get(
        int(CN.CNContactStore.authorizationStatusForEntityType_(CN.CNEntityTypeContacts)), "unknown")


def _contacts_request() -> bool:
    import Contacts as CN

    store = CN.CNContactStore.alloc().init()
    return _wait(lambda cb: store.requestAccessForEntityType_completionHandler_(CN.CNEntityTypeContacts, cb))


def _accessibility() -> str:
    import ApplicationServices as AS

    return "granted" if AS.AXIsProcessTrusted() else "not_determined"


def _accessibility_request() -> bool:
    import ApplicationServices as AS

    opts = {AS.kAXTrustedCheckOptionPrompt: True}
    trusted = bool(AS.AXIsProcessTrustedWithOptions(opts))
    if not trusted:
        open_settings("accessibility")
    return trusted


def _screen() -> str:
    import Quartz

    return "granted" if Quartz.CGPreflightScreenCaptureAccess() else "not_determined"


def _screen_request() -> bool:
    import Quartz

    return bool(Quartz.CGRequestScreenCaptureAccess())


_automation_cache: dict[str, str] = {}


def _installed(bundle: str) -> bool:
    try:
        from AppKit import NSWorkspace

        return NSWorkspace.sharedWorkspace().URLForApplicationWithBundleIdentifier_(bundle) is not None
    except Exception:
        return False


def _running(bundle: str) -> bool:
    try:
        from AppKit import NSRunningApplication

        return bool(NSRunningApplication.runningApplicationsWithBundleIdentifier_(bundle))
    except Exception:
        return False


def _fourcc(code: str) -> int:
    return int.from_bytes(code.encode("ascii"), "big")


def ae_permission(bundle: str, ask: bool = False) -> str:
    """May JARVIS control this app with Apple Events? Asked of macOS directly, from JARVIS's own process
    (AEDeterminePermissionToAutomateTarget): 'granted', 'denied', 'not_determined' or 'not_running'.
    With ask=True macOS shows its "Allow JARVIS to control …?" prompt if it hasn't been answered (this
    blocks until it is: never call it on the main thread)."""
    import ctypes

    cs = ctypes.CDLL("/System/Library/Frameworks/CoreServices.framework/CoreServices")

    class AEDesc(ctypes.Structure):
        _fields_ = [("descriptorType", ctypes.c_uint32), ("dataHandle", ctypes.c_void_p)]

    cs.AECreateDesc.argtypes = [ctypes.c_uint32, ctypes.c_void_p, ctypes.c_long, ctypes.POINTER(AEDesc)]
    cs.AECreateDesc.restype = ctypes.c_int16
    cs.AEDisposeDesc.argtypes = [ctypes.POINTER(AEDesc)]
    cs.AEDeterminePermissionToAutomateTarget.argtypes = [ctypes.POINTER(AEDesc), ctypes.c_uint32, ctypes.c_uint32,
                                                         ctypes.c_bool]
    cs.AEDeterminePermissionToAutomateTarget.restype = ctypes.c_int32
    data = bundle.encode("utf-8")
    desc = AEDesc()
    if cs.AECreateDesc(_fourcc("bund"), data, len(data), ctypes.byref(desc)) != 0:
        return "unknown"
    try:
        r = cs.AEDeterminePermissionToAutomateTarget(ctypes.byref(desc), _fourcc("****"), _fourcc("****"), bool(ask))
    finally:
        cs.AEDisposeDesc(ctypes.byref(desc))
    return {0: "granted", -1743: "denied", -1744: "not_determined", -600: "not_running"}.get(int(r), "unknown")


def ae_ask(bundle: str, seconds: float = 90.0) -> str:
    """Ask macOS (its "Allow JARVIS to control …?" prompt), waiting at most `seconds` for an answer: an ignored
    prompt mustn't hold a request up for ever. 'pending' if it's still unanswered."""
    box: dict = {}

    def run():
        box["st"] = ae_permission(bundle, ask=True)
    t = threading.Thread(target=run, daemon=True, name=f"ask-control-{bundle}")
    t.start()
    t.join(seconds)
    return box.get("st", "pending")


ME = "com.jarvisassistant.jarvis"


def tcc_apple_events() -> dict[str, str]:
    """{app bundle: 'granted' | 'denied'} for the apps JARVIS was allowed or refused, read from macOS's own
    privacy records (needs Full Disk Access; empty without it). The ground truth for app control."""
    import sqlite3
    from pathlib import Path

    out: dict[str, str] = {}
    for db in (Path("~/Library/Application Support/com.apple.TCC/TCC.db").expanduser(),
               Path("/Library/Application Support/com.apple.TCC/TCC.db")):
        try:
            con = sqlite3.connect(f"file:{db}?mode=ro&immutable=1", uri=True, timeout=2)
            try:
                rows = con.execute("SELECT indirect_object_identifier, auth_value FROM access WHERE "
                                   "service = 'kTCCServiceAppleEvents' AND client = ?", (ME,)).fetchall()
            finally:
                con.close()
        except Exception:
            continue
        for target, value in rows:
            if target and target not in out:
                out[target] = "granted" if int(value or 0) == 2 else "denied"
    return out


def control_status(bundle: str) -> str:
    """App control for one app, as truly as can be told without a prompt: the privacy records first (when
    readable), then macOS's own check."""
    rec = tcc_apple_events().get(bundle)
    return rec if rec else ae_permission(bundle)


def _launch_hidden(bundle: str) -> bool:
    import time

    subprocess.run(["open", "-g", "-j", "-b", bundle], capture_output=True, timeout=20)   # hidden, behind
    for _ in range(40):
        if _running(bundle):
            return True
        time.sleep(0.25)
    return False


def _ask_to_control(bundle: str, name: str) -> str:
    """macOS's "Allow JARVIS to control …?" for one app (it must be running to be asked about: if it isn't,
    it's opened hidden for the moment and closed again)."""
    st = control_status(bundle)
    if st in ("granted", "denied"):
        return st
    opened = False
    if st == "not_running":
        opened = _launch_hidden(bundle)
    try:
        return ae_ask(bundle)
    finally:
        if opened and bundle not in ("com.apple.systemevents", "com.apple.finder"):
            subprocess.run(["/usr/bin/osascript", "-e", f'tell application id "{bundle}" to quit'],
                           capture_output=True, text=True, timeout=20)


def automation_targets() -> list[tuple[str, str]]:
    return [(b, n) for b, n in AUTOMATION_TARGETS if b in ("com.apple.systemevents", "com.apple.shortcuts.events")
            or _installed(b)]


def automation_status(prompt: bool = False) -> dict[str, str]:
    """{app: status} for every app JARVIS drives that's on this Mac. Read without prompting; prompt=True
    asks macOS about each one not yet answered, one after another."""
    out = {}
    for bundle, name in automation_targets():
        try:
            if prompt:
                out[name] = _ask_to_control(bundle, name)
            else:
                st = control_status(bundle)
                if st == "not_running" and bundle == "com.apple.systemevents":
                    _launch_hidden(bundle)                  # a background helper: cheap to start, needed to ask
                    st = control_status(bundle)
                out[name] = st
        except Exception as exc:
            log.debug("automation %s: %s", name, exc)
            out[name] = "unknown"
    _automation_cache["apps"] = out
    return out


def _automation_probe(prompt: bool) -> str:
    """App control as one status: System Events' (the hub for most automation). Asking (prompt=True) goes
    through every app JARVIS drives at once."""
    apps = automation_status(prompt)
    st = apps.get("System Events", "unknown")
    return "not_determined" if st in ("not_running", "unknown") and not prompt else st


def automation_refused() -> list[str]:
    """Apps JARVIS was refused control of when setup asked (System Settings › Privacy › Automation fixes it)."""
    return [n for n, st in (_automation_cache.get("apps") or {}).items() if st == "denied"]


def automation_summary() -> str:
    """'Music, Messages and Notes allowed; Mail refused' (for Settings)."""
    apps = _automation_cache.get("apps") or {}
    ok = [n for n, st in apps.items() if st == "granted"]
    no = [n for n, st in apps.items() if st == "denied"]
    parts = []
    if ok:
        parts.append(", ".join(ok) + " allowed")
    if no:
        parts.append(", ".join(no) + " refused (System Settings › Privacy & Security › Automation)")
    return "; ".join(parts)


def _notifications() -> str:
    import threading

    try:
        import UserNotifications as UN
    except ImportError:
        return "unavailable"
    box, done = {}, threading.Event()

    def got(settings):
        box["s"] = int(settings.authorizationStatus())
        done.set()
    UN.UNUserNotificationCenter.currentNotificationCenter().getNotificationSettingsWithCompletionHandler_(got)
    done.wait(5)
    # 0 not determined · 1 denied · 2 authorised · 3 provisional · 4 ephemeral
    return {0: "not_determined", 1: "denied", 2: "granted", 3: "granted", 4: "granted"}.get(box.get("s"), "unknown")


def _notifications_request() -> bool:
    """macOS asks with a notification of its own, top right ("JARVIS would like to send you notifications",
    Allow under Options). Easy to miss, so this waits only a short while: "Allow all" carries on, and the row
    says where to answer it (or opens the right page of System Settings)."""
    import UserNotifications as UN

    opts = UN.UNAuthorizationOptionAlert | UN.UNAuthorizationOptionSound | UN.UNAuthorizationOptionBadge
    return _wait(lambda cb: UN.UNUserNotificationCenter.currentNotificationCenter()
                 .requestAuthorizationWithOptions_completionHandler_(opts, cb), seconds=25)


def _full_disk() -> str:
    """Full Disk Access has no API: try reading a file only it unlocks (the system's privacy database)."""
    from pathlib import Path

    for p in (Path("~/Library/Application Support/com.apple.TCC/TCC.db").expanduser(),
              Path("/Library/Application Support/com.apple.TCC/TCC.db")):
        try:
            with open(p, "rb") as fh:
                fh.read(16)
            return "granted"
        except PermissionError:
            return "denied"
        except OSError:
            continue
    return "unknown"


# ── public API ────────────────────────────────────────────────────────────
def status(key: str) -> str:
    if not IS_MAC:
        return "unavailable"
    try:
        return {
            "microphone": lambda: _av("audio"),
            "camera": lambda: _av("video"),
            "calendar": lambda: _ek("event"),
            "reminders": lambda: _ek("reminder"),
            "contacts": _contacts,
            "accessibility": _accessibility,
            "screen": _screen,
            "automation": lambda: _automation_probe(False),
            "full_disk": _full_disk,
            "notifications": _notifications,
        }[key]()
    except Exception as exc:
        log.warning("permission status %s failed: %s", key, exc)
        return "unknown"


def request(key: str) -> str:
    """Trigger the system prompt (blocks until answered). If already denied, open Settings."""
    if not IS_MAC:
        return "unavailable"
    current = status(key)
    if current == "granted":
        return current
    if current == "denied" and key not in ("automation",):
        open_settings(key)
        return current
    try:
        if key == "microphone":
            _av_request("audio")
        elif key == "camera":
            _av_request("video")
        elif key == "calendar":
            _ek_request("event")
        elif key == "reminders":
            _ek_request("reminder")
        elif key == "contacts":
            _contacts_request()
        elif key == "accessibility":
            _accessibility_request()
        elif key == "screen":
            if not _screen_request():
                open_settings("screen")
        elif key == "automation":
            if _automation_probe(True) == "denied":
                open_settings("automation")
        elif key == "full_disk":
            open_settings("full_disk")      # macOS has no prompt for this one: you switch it on in Settings
        elif key == "notifications":
            _notifications_request()
    except Exception as exc:
        log.warning("permission request %s failed: %s", key, exc)
    return status(key)


def all_status() -> list[dict]:
    out = [{**p, "status": status(p["key"])} for p in CATALOG]
    for p in out:
        if p["key"] == "automation" and automation_summary():
            p["detail"] = automation_summary()
    return out


def request_all(keys: list[str] | None = None, progress=None) -> list[dict]:
    """Ask for every permission JARVIS uses, one after another, so a fresh setup is one sitting: each
    system prompt in turn; for the three macOS has no prompt for (Accessibility, Screen Recording, Full
    Disk Access) the right page of System Settings opens. Already-granted ones are skipped."""
    out = []
    for p in CATALOG:
        if keys and p["key"] not in keys:
            continue
        before = status(p["key"])
        if progress:
            progress(p["key"], "asking" if before != "granted" else "granted")
        after = before if before == "granted" else request(p["key"])
        out.append({**p, "status": after})
        if progress:
            progress(p["key"], after)
    return out


def open_settings(key: str) -> None:
    pane = SETTINGS_PANES.get(key)
    if not pane or not IS_MAC:
        return
    if key == "notifications":                   # its own page, not Privacy & Security: JARVIS's entry there
        url = "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=com.jarvisassistant.jarvis"
    else:
        url = f"x-apple.systempreferences:com.apple.preference.security?{pane}"
    subprocess.run(["/usr/bin/open", url], capture_output=True)


def signing_kind(bundle) -> str:
    """How the installed app is signed: "local" (this Mac's stable JARVIS identity: permissions
    survive updates), "adhoc" (each update looks like a new app to macOS), or "unknown"."""
    if not IS_MAC or not bundle:
        return "unknown"
    try:
        out = subprocess.run(["/usr/bin/codesign", "-dvv", str(bundle)], capture_output=True, text=True,
                             timeout=20).stderr
    except Exception:
        return "unknown"
    if "Authority=JARVIS Local Code Signing" in out:
        return "local"
    if "Signature=adhoc" in out:
        return "adhoc"
    return "unknown"

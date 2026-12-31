"""Direct window actions: minimise, restore, close, full screen, scroll a named window, dismiss
notifications. Each uses the window's own controls through Accessibility (no screenshot, no hunting
for buttons), checks it worked, and says what's on screen now, so JARVIS needn't look again.
"""
from __future__ import annotations

import logging
import time

from jarvis.mac.system import IS_MAC

log = logging.getLogger("jarvis.windows")


def _ax():
    import ApplicationServices as AS

    return AS


def _attr(el, name):
    if el is None:
        return None
    try:
        err, val = _ax().AXUIElementCopyAttributeValue(el, name, None)
        return val if err == 0 else None
    except Exception:
        return None


def _set(el, name, value) -> bool:
    try:
        return _ax().AXUIElementSetAttributeValue(el, name, value) == 0
    except Exception:
        return False


def _press(el, action: str = "AXPress") -> bool:
    try:
        return el is not None and _ax().AXUIElementPerformAction(el, action) == 0
    except Exception:
        return False


def _frame(el):
    from jarvis.mac.screen_elements import _frame as frame

    return frame(el)


# ── which app ─────────────────────────────────────────────────────────────────────────────────────
def target(app: str = "", cfg=None, memory=None) -> tuple[int, str]:
    """(pid, name) of the app meant: by name (aliases and window titles count), else the one in front
    that isn't JARVIS. Raises LookupError with likely names when nothing matches."""
    from AppKit import NSRunningApplication

    from jarvis.mac import apps
    from jarvis.mac.screen_elements import frontmost, running_apps, window_owners

    if not (app or "").strip():
        return frontmost()
    pool, owners = [], window_owners()
    for pid, name in running_apps():
        a = NSRunningApplication.runningApplicationWithProcessIdentifier_(pid)
        if a is None:                       # just opened: AppKit hasn't caught up, the window server has
            if pid in owners:
                pool.append({"name": name, "display": "", "bundle": "", "path": "", "pid": pid})
            continue
        if a.activationPolicy() != 0 and pid not in owners:   # agents and helpers, unless a window is showing
            continue
        pool.append({"name": str(a.localizedName() or name), "display": "", "bundle": str(a.bundleIdentifier() or ""),
                     "path": str(a.bundleURL().path() if a.bundleURL() else ""), "pid": pid})
    hit, maybe = apps.match(app, pool, apps.aliases(cfg, memory), apps.window_titles())
    if hit is None:                         # anything running at all, by the window server's names
        every = [{"name": n, "display": "", "bundle": "", "path": "", "pid": p} for p, n in running_apps()]
        hit, _ = apps.match(app, every, apps.aliases(cfg, memory))
    if hit is None:
        err = LookupError(f"{app} isn't open" + (f" (open now: {', '.join(maybe[:4])})" if maybe else "") + ".")
        err.expected = True
        raise err
    return hit["pid"], hit["name"]


def _windows(pid: int) -> list:
    return list(_attr(_ax().AXUIElementCreateApplication(pid), "AXWindows") or [])


def _front(pid: int):
    app = _ax().AXUIElementCreateApplication(pid)
    return _attr(app, "AXFocusedWindow") or _attr(app, "AXMainWindow") or next(iter(_windows(pid)), None)


def _button(win, subrole: str):
    for c in _attr(win, "AXChildren") or []:
        if _attr(c, "AXSubrole") == subrole:
            return c
    return None


def state(pid: int, name: str) -> dict:
    """What that app shows now: its front window, how many windows, minimised or full screen."""
    wins = _windows(pid)
    win = _front(pid)
    return {"app": name, "window": str(_attr(win, "AXTitle") or "") if win is not None else "",
            "windows": len(wins), "minimized": sum(1 for w in wins if _attr(w, "AXMinimized")),
            "full_screen": bool(_attr(win, "AXFullScreen")) if win is not None else False}


def _keys(pid: int, name: str, combo: str) -> None:
    from jarvis.mac import control

    control.bring_to_front(pid, name)
    time.sleep(0.15)
    control.press(combo)


def _wait(test, seconds: float = 1.5) -> bool:
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if test():
            return True
        time.sleep(0.08)
    return test()


# ── actions ───────────────────────────────────────────────────────────────────────────────────────
def minimize(app: str = "", cfg=None, memory=None) -> dict:
    pid, name = target(app, cfg, memory)
    win = _front(pid)
    if win is None:
        return {"did": "nothing", "why": f"{name} has no window open", **state(pid, name)}
    if not (_set(win, "AXMinimized", True) and _wait(lambda: bool(_attr(win, "AXMinimized")))):
        if not _press(_button(win, "AXMinimizeButton")):
            _keys(pid, name, "cmd+m")
        _wait(lambda: bool(_attr(win, "AXMinimized")))
    ok = bool(_attr(win, "AXMinimized"))
    return {"did": f"minimised {name}" if ok else f"tried to minimise {name}, but it's still showing", "ok": ok,
            **state(pid, name)}


def restore(app: str, cfg=None, memory=None) -> dict:
    from jarvis.mac import control

    pid, name = target(app, cfg, memory)
    back = 0
    for w in _windows(pid):
        if _attr(w, "AXMinimized") and _set(w, "AXMinimized", False):
            back += 1
    control.bring_to_front(pid, name)
    return {"did": f"brought back {back} window{'s' if back != 1 else ''} of {name}" if back else f"brought {name} to the front",
            "ok": True, **state(pid, name)}


def close(app: str = "", cfg=None, memory=None) -> dict:
    pid, name = target(app, cfg, memory)
    win = _front(pid)
    if win is None:
        return {"did": "nothing", "why": f"{name} has no window open", **state(pid, name)}
    before, title = len(_windows(pid)), str(_attr(win, "AXTitle") or "")
    if not _press(_button(win, "AXCloseButton")):
        _keys(pid, name, "cmd+w")
    ok = _wait(lambda: len(_windows(pid)) < before or str(_attr(_front(pid), "AXTitle") or "") != title)
    out = {"did": f"closed {name}'s window" + (f" “{title}”" if title else "") if ok else
           f"asked {name} to close the window; it's still open (it may be asking to save)", "ok": ok}
    return {**out, **state(pid, name)}


def full_screen(app: str = "", on: bool = True, cfg=None, memory=None) -> dict:
    pid, name = target(app, cfg, memory)
    win = _front(pid)
    if win is None:
        return {"did": "nothing", "why": f"{name} has no window open", **state(pid, name)}
    if bool(_attr(win, "AXFullScreen")) == on:
        return {"did": f"{name} is already {'full screen' if on else 'in a window'}", "ok": True, **state(pid, name)}
    if not (_set(win, "AXFullScreen", bool(on)) and _wait(lambda: bool(_attr(win, "AXFullScreen")) == on, 2.5)):
        if not (on and _press(_button(win, "AXFullScreenButton"))):
            _keys(pid, name, "ctrl+cmd+f")
        _wait(lambda: bool(_attr(win, "AXFullScreen")) == on, 2.5)
    ok = bool(_attr(win, "AXFullScreen")) == on
    return {"did": (f"made {name} full screen" if on else f"took {name} out of full screen") if ok else
            f"asked {name} to {'go full screen' if on else 'leave full screen'}; it didn't change", "ok": ok,
            **state(pid, name)}


def _scroll_area(win):
    """The biggest scrollable area in a window (a chat, a page, a list), and its vertical scroll bar."""
    best, best_area, stack = None, 0.0, [(win, 0)]
    while stack:
        el, depth = stack.pop()
        if _attr(el, "AXRole") in ("AXScrollArea", "AXWebArea"):
            fr = _frame(el)
            if fr and fr[2] * fr[3] > best_area:
                best, best_area = el, fr[2] * fr[3]
        if depth < 8:
            stack += [(k, depth + 1) for k in list(_attr(el, "AXChildren") or [])[:60]]
    return best


def _position(area) -> float | None:
    bar = _attr(area, "AXVerticalScrollBar")
    v = _attr(bar, "AXValue") if bar is not None else None
    try:
        return round(float(v) * 100) if v is not None else None
    except Exception:
        return None


def scroll(app: str = "", direction: str = "down", amount: int = 5, cfg=None, memory=None) -> dict:
    """Scroll a named app's window (its main scrolling area) without you moving the pointer there."""
    import Quartz

    pid, name = target(app, cfg, memory)
    win = _front(pid)
    if win is None:
        return {"did": "nothing", "why": f"{name} has no window open", **state(pid, name)}
    area = _scroll_area(win) or win
    fr = _frame(area) or _frame(win)
    if not fr:
        return {"did": "nothing", "why": f"couldn't tell where {name}'s window is", **state(pid, name)}
    before = _position(area)
    pt = (fr[0] + fr[2] / 2, fr[1] + fr[3] / 2)
    home = Quartz.CGEventGetLocation(Quartz.CGEventCreate(None))
    n = max(1, min(int(amount or 5), 50))
    dy = -n if direction == "down" else n if direction == "up" else 0
    dx = -n if direction == "right" else n if direction == "left" else 0
    Quartz.CGWarpMouseCursorPosition(pt)                  # scrolling goes to the window under the pointer
    time.sleep(0.03)
    for _ in range(3):                                    # a few notches read as one smooth scroll
        ev = Quartz.CGEventCreateScrollWheelEvent(None, Quartz.kCGScrollEventUnitLine, 2, round(dy / 3) or dy,
                                                  round(dx / 3) or dx)
        Quartz.CGEventSetLocation(ev, pt)
        Quartz.CGEventSetFlags(ev, 0)
        Quartz.CGEventPost(Quartz.kCGHIDEventTap, ev)
        time.sleep(0.02)
    time.sleep(0.12)
    Quartz.CGWarpMouseCursorPosition(home)                # the pointer goes back where you left it
    after = _position(area)
    if before is not None and after == before and direction in ("up", "down"):
        # the window didn't take the scroll (some don't from a synthetic wheel): move its scroll bar instead
        bar = _attr(area, "AXVerticalScrollBar")
        step = min(0.5, 0.02 * n)
        goal = max(0.0, min(1.0, before / 100 + (step if direction == "down" else -step)))
        if bar is not None and _set(bar, "AXValue", goal):
            time.sleep(0.1)
            after = _position(area)
    out = {"did": f"scrolled {name} {direction}", "ok": True, **state(pid, name)}
    if after is not None:
        out["position"] = f"{after}% of the way down"
        if before is not None and after == before:
            out["note"] = "the position didn't move: it may already be at the end"
    return out


def dismiss_notifications() -> dict:
    """Close the notification banners and alerts on screen (Notification Center's own Close / Clear)."""
    from AppKit import NSRunningApplication

    apps = NSRunningApplication.runningApplicationsWithBundleIdentifier_("com.apple.notificationcenterui")
    if not apps:
        return {"did": "nothing", "dismissed": 0, "why": "Notification Center isn't running"}
    root = _ax().AXUIElementCreateApplication(int(apps[0].processIdentifier()))
    dismissed, stack, seen = 0, [(root, 0)], 0
    while stack and seen < 1500:
        el, depth = stack.pop()
        seen += 1
        try:
            err, names = _ax().AXUIElementCopyActionNames(el, None)
        except Exception:
            err, names = 1, None
        if err == 0 and names:
            for a in names:
                a = str(a)
                label = a.split("\n")[0].removeprefix("Name:").strip().lower()
                if label in ("close", "clear", "clear all", "dismiss") and _press(el, a):
                    dismissed += 1
                    break
        if depth < 14:
            stack += [(k, depth + 1) for k in list(_attr(el, "AXChildren") or [])[:80]]
    return {"did": f"dismissed {dismissed} notification{'s' if dismissed != 1 else ''}" if dismissed else
            "found no notification to dismiss", "dismissed": dismissed, "ok": dismissed > 0}


def available() -> bool:
    return IS_MAC

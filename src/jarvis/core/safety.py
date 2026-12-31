"""Which actions need your say-so.

JARVIS just does routine things (minimise a window, scroll, open an app, read a file, make a document)
and asks first only when an action is hard to undo or reaches other people:

  destructive   deleting or overwriting files, emptying the bin, erasing disks, killing processes
  outbound      sending or posting a message, email or comment as you
  money         buying, paying, transferring, subscribing
  privileged    administrator rights, passwords and keychains, security and privacy settings
  system        shutting down, restarting, logging out, installing or removing software

Each check returns None (just do it) or an Ask: what he'd say ("delete Report.pdf") and a `kind`
that names the class of action, so "yes, and don't ask again" can cover that class from then on.
"""
from __future__ import annotations

import re
import shlex
from dataclasses import dataclass


# Kinds that are asked every time, even after "don't ask again": they reach other people, spend money,
# delete things, or hand over the keys to the Mac.
ALWAYS_ASK = re.compile(r"send|money|admin|secrets|pipe-to-shell|sudo|security-|tool:send_|power|diskutil|"
                        r"system-write|tccutil|csrutil|delete|trash|:rm\b|rmdir|srm|shred|unlink|truncate|:dd\b|mkfs|"
                        r"git-reset|git-clean|git-discard", re.IGNORECASE)


def can_stand(kind: str | None) -> bool:
    """Can "yes, and don't ask again" cover this kind of action from now on?"""
    return bool(kind) and not ALWAYS_ASK.search(kind or "")


@dataclass(frozen=True)
class Ask:
    action: str          # finishes "Shall I …?"
    kind: str            # e.g. "shell:rm", "applescript:delete": what a standing "always" covers


# ── shell ─────────────────────────────────────────────────────────────────────────────────────────
# commands that change the system or can't be undone, whatever their arguments
_SHELL_RISKY = {
    "rm": "delete files", "rmdir": "delete folders", "srm": "delete files", "shred": "destroy files",
    "unlink": "delete a file", "truncate": "empty a file", "dd": "write raw disk data",
    "sudo": "use administrator rights", "su": "switch user", "doas": "use administrator rights",
    "mkfs": "format a disk", "newfs_apfs": "format a disk", "fdisk": "change disk partitions",
    "kill": "stop a process", "killall": "stop apps", "pkill": "stop processes",
    "launchctl": "change background services", "shutdown": "shut the Mac down", "reboot": "restart the Mac",
    "halt": "halt the Mac", "csrutil": "change system security", "spctl": "change app security",
    "nvram": "change firmware settings", "bless": "change the startup disk", "tccutil": "reset privacy permissions",
    "chown": "change file ownership", "passwd": "change a password", "dscl": "change user accounts",
    "networksetup": "change network settings", "pmset": "change power settings", "systemsetup": "change system settings",
    "scp": "copy files to another machine", "rsync": "sync files", "ssh": "run commands on another machine",
    "sftp": "transfer files", "ftp": "transfer files", "crontab": "change scheduled jobs",
}
# commands that are fine except for some sub-commands
_SHELL_SUB = {
    "git": {"push": "push to a remote", "reset": "reset the repository", "clean": "delete untracked files",
            "rebase": "rewrite history"},
    "brew": {"install": "install software", "uninstall": "remove software", "remove": "remove software",
             "upgrade": "upgrade software", "reinstall": "reinstall software", "cleanup": "delete old versions",
             "untap": "remove a source"},
    "pip": {"install": "install Python packages", "uninstall": "remove Python packages"},
    "pip3": {"install": "install Python packages", "uninstall": "remove Python packages"},
    "npm": {"install": "install packages", "uninstall": "remove packages", "publish": "publish a package",
            "i": "install packages"},
    "diskutil": {"erase": "erase a disk", "eraseDisk": "erase a disk", "eraseVolume": "erase a volume",
                 "partitionDisk": "partition a disk", "zeroDisk": "wipe a disk", "secureErase": "wipe a disk",
                 "unmountDisk": "unmount a disk", "apfs": "change disk volumes"},
    "defaults": {"write": "change a setting", "delete": "delete a setting"},
    "security": {"delete-keychain": "delete a keychain", "delete-generic-password": "delete a password",
                 "delete-internet-password": "delete a password", "find-generic-password": "read a password",
                 "find-internet-password": "read a password", "dump-keychain": "read the keychain"},
    "chmod": {"-R": "change permissions on a whole folder"},
    "mv": {},            # handled below: only a move out of the home folder or onto system paths
    "softwareupdate": {"-i": "install system updates", "--install": "install system updates"},
    "osascript": {},     # a script inside a script: judged by its own text
}
_SHELL_SPLIT = re.compile(r"\|\||&&|;|\||\n|\$\(|`|\)")
_SYSTEM_PATH = re.compile(r"(^|\s)(/System|/usr|/bin|/sbin|/etc|/Library|/private|/var|/Applications)(/|\s|$)")


def _segments(command: str) -> list[list[str]]:
    out = []
    for part in _SHELL_SPLIT.split(command or ""):
        part = part.strip()
        if not part:
            continue
        try:
            words = shlex.split(part, posix=True)
        except ValueError:
            words = part.split()
        while words and re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*=.*", words[0]):     # FOO=bar cmd
            words = words[1:]
        while words and words[0] in ("command", "exec", "time", "nohup", "env", "xargs", "nice"):
            words = words[1:]
        if words:
            out.append(words)
    return out


def shell(command: str) -> Ask | None:
    """None if a shell command is routine; otherwise what to ask."""
    cmd = (command or "").strip()
    if not cmd:
        return None
    if re.search(r"(curl|wget)\b[^|]*\|\s*(ba|z|)sh\b", cmd):
        return Ask(f"download and run a script from the internet ({_short(cmd)})", "shell:pipe-to-shell")
    if re.search(r"(^|[^<>&0-9])>\s*/(?!dev/null|tmp/|private/tmp/)", cmd):
        return Ask(f"write over a system file ({_short(cmd)})", "shell:system-write")
    for words in _segments(cmd):
        name = words[0].rsplit("/", 1)[-1]
        if name in _SHELL_RISKY:
            return Ask(f"{_SHELL_RISKY[name]}: {_short(cmd)}", f"shell:{name}")
        if name == "find" and any(w in ("-delete", "rm") or w.startswith("-exec") and "rm" in words for w in words):
            return Ask(f"delete files: {_short(cmd)}", "shell:rm")
        if name == "mv" and _SYSTEM_PATH.search(" " + " ".join(words[1:])):
            return Ask(f"move system files: {_short(cmd)}", "shell:mv-system")
        if name == "osascript":
            script = " ".join(w for w in words[1:] if w != "-e")
            ask = applescript(script)
            if ask:
                return ask
        subs = _SHELL_SUB.get(name)
        if subs:
            for w in words[1:]:
                what = subs.get(w)
                if what:
                    return Ask(f"{what}: {_short(cmd)}", f"shell:{name}-{w}")
        if name == "git" and len(words) > 1 and words[1] in ("checkout", "restore") and "--" in words:
            return Ask(f"discard changes: {_short(cmd)}", "shell:git-discard")
    return None


# ── AppleScript ───────────────────────────────────────────────────────────────────────────────────
_AS_RISKY = [
    (r"\bdo shell script\b", None),                                     # judged by the command inside
    (r"\bwith administrator privileges\b", ("use administrator rights", "applescript:admin")),
    (r"\b(delete|erase)\b", ("delete something", "applescript:delete")),
    (r"\bempty\s+(the\s+)?trash\b", ("empty the bin", "applescript:empty-trash")),
    (r"\bmove\b.*\bto\s+(the\s+)?trash\b", ("move files to the bin", "applescript:trash")),
    (r"\b(send|reply|forward|post|publish)\b", ("send something as you", "applescript:send")),
    (r"\b(buy|purchase|checkout|pay)\b", ("buy or pay for something", "applescript:money")),
    (r"\b(restart|shut\s*down|log\s*out)\b", ("restart, shut down or log out", "applescript:power")),
    (r"\bkeychain\b|\bpassword\b", ("touch passwords or the keychain", "applescript:secrets")),
    (r"\b(install|uninstall)\b", ("install or remove software", "applescript:install")),
]
_MESSAGING_APPS = r"Messages|Mail|Mailspring|WhatsApp|Slack|Discord|Microsoft Teams|Teams|Telegram|Signal|Outlook|Spark"


def applescript(script: str) -> Ask | None:
    """None if an AppleScript is routine (windows, scrolling, playback, reading); otherwise what to ask."""
    s = script or ""
    low = re.sub(r'"[^"]*"', '""', s)                   # judge the commands, not the words inside quoted text
    for pattern, what in _AS_RISKY:
        if not re.search(pattern, low, re.IGNORECASE):
            continue
        if what is None:                                # do shell script "…": judge the command itself
            inner = re.findall(r'do shell script\s+"((?:[^"\\]|\\.)*)"', s, re.IGNORECASE)
            if not inner:
                return Ask("run a shell command from a script", "applescript:shell")
            for c in inner:
                ask = shell(c.replace('\\"', '"'))
                if ask:
                    return ask
            continue
        return Ask(f"{what[0]} with a script", what[1])
    # typing Return into a messaging app sends whatever is in the box
    if re.search(rf'tell (application |application process |process )"({_MESSAGING_APPS})"', s) and re.search(
            r"key code (36|76)\b|keystroke return|keystroke \(?ASCII character (10|13)\)?", s, re.IGNORECASE):
        return Ask("send a message by pressing Return in a chat app", "applescript:send")
    return None


# ── typing and clicking ───────────────────────────────────────────────────────────────────────────
_SEND_LABEL = re.compile(r"\b(message|reply|comment|post|tweet|chat|send|email|compose)\b", re.IGNORECASE)


def submit(app: str, label: str) -> bool:
    """Is pressing Return after typing here sending something to other people (not a search or a form)?"""
    return bool(re.fullmatch(rf"({_MESSAGING_APPS})", (app or "").strip(), re.IGNORECASE)
                or _SEND_LABEL.search(label or ""))


def _short(text: str, n: int = 90) -> str:
    t = " ".join((text or "").split())
    return t if len(t) <= n else t[: n - 1] + "…"

"""One-click update: run the same installer as the one-line install command, in the background.

The installer is fetched from the latest published release (never a branch) and checked against that
release's published checksums before it runs. It then downloads the build, checks it the same way,
swaps it into /Applications, re-signs it with this Mac's private JARVIS identity (so every permission
survives the update) and reopens JARVIS. It quits this running copy itself, so it runs in its own
session and outlives us.
"""
from __future__ import annotations

import hashlib
import logging
import subprocess
import threading
from pathlib import Path

log = logging.getLogger("jarvis.update")

RELEASE = "https://github.com/BireshwarChakravarty/JarvisServer/releases/latest/download"
INSTALLER = "install-app.sh"


def verified_installer(dest: Path, get=None) -> Path:
    """Downloads the latest release's installer and its checksums; returns the installer's path only
    if it matches the published checksum."""
    if get is None:
        import httpx

        def get(url: str) -> bytes:
            r = httpx.get(url, follow_redirects=True, timeout=60)
            r.raise_for_status()
            return r.content
    sums = get(f"{RELEASE}/SHA256SUMS.txt").decode()
    expected = next((line.split()[0] for line in sums.splitlines() if line.strip().endswith(f" {INSTALLER}")), None)
    if not expected:
        raise RuntimeError("the release lists no checksum for its installer")
    script = get(f"{RELEASE}/{INSTALLER}")
    got = hashlib.sha256(script).hexdigest()
    if got != expected:
        raise RuntimeError(f"the installer doesn't match its published checksum ({got[:12]}… vs {expected[:12]}…)")
    dest.write_bytes(script)
    dest.chmod(0o700)
    return dest


def start_update(home: Path) -> Path:
    logfile = home / "update.log"
    with open(logfile, "a") as fh:
        fh.write("\n── update started ──\n")

    def run() -> None:
        try:
            script = verified_installer(home / INSTALLER)
        except Exception as exc:
            log.warning("update not started: %s", exc)
            with open(logfile, "a") as fh:
                fh.write(f"Update not started: {exc}\n")
            return
        with open(logfile, "a") as out:
            subprocess.Popen(["/bin/bash", str(script)], start_new_session=True,
                             stdin=subprocess.DEVNULL, stdout=out, stderr=out)
        log.info("update started; log at %s", logfile)

    threading.Thread(target=run, name="update", daemon=True).start()
    return logfile

"""The whole app is free of names used before they're set or never defined: the kind of slip that only shows
up when that line finally runs on a Mac (a scroll helper once shadowed its own lookup function)."""
import subprocess
import sys
from pathlib import Path

import pytest

SRC = Path(__file__).resolve().parent.parent / "src" / "jarvis"


def test_no_name_is_used_before_it_is_set_or_left_undefined():
    pytest.importorskip("pyflakes")
    out = subprocess.run([sys.executable, "-m", "pyflakes", str(SRC)], capture_output=True, text=True).stdout
    bad = [line for line in out.splitlines() if "referenced before assignment" in line or "undefined name" in line]
    assert bad == [], "\n".join(bad)

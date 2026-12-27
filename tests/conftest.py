import os
import sys
import tempfile
from pathlib import Path

# the package lives in src/; its data folder goes somewhere disposable, never ~/.jarvis
sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "src"))
os.environ.setdefault("JARVIS_HOME", tempfile.mkdtemp(prefix="jarvis-test-"))

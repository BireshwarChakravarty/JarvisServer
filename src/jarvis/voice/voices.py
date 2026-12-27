"""JARVIS's voices: Phonon's British English voices. Kept free of heavy imports, so loading the
settings can use it."""
from __future__ import annotations

# His voices: Phonon's British English voices (catalog ids pinned in jarvis.models). Edwin is the default.
VOICES = {
    "edwin": {"name": "Edwin", "id": "zUCxzrOrugTSis03", "label": "Edwin", "about": "Firm and efficient, with tidy diction"},
    "hugh": {"name": "Hugh", "id": "YyKcxPG7iIgS3jsK", "label": "Hugh", "about": "Soft, close and sincere"},
    "alfie": {"name": "Alfie", "id": "X6NceqF285Gr04gb", "label": "Alfie", "about": "Punchy and bright, younger"},
    "spencer": {"name": "Spencer", "id": "JOW0vchyswkQUMDS", "label": "Spencer", "about": "Light, patient and unhurried"},
    "toby": {"name": "Toby", "id": "dME3IWyZBvmh1n1q", "label": "Toby", "about": "Sparky and to the point"},
    "teddy": {"name": "Teddy", "id": "Zn7g6NxLqXlJb7Qi", "label": "Teddy", "about": "Quick and lively, younger"},
}
DEFAULT_VOICE = "edwin"


def voice_key(voice: str | None) -> str:
    """The voice to use for a saved choice: voices earlier versions offered (Kokoro, Qwen) become Edwin."""
    v = str(voice or "").strip().lower()
    return v if v in VOICES else DEFAULT_VOICE

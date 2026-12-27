"""His voice and hearing stay on this Mac: no Gemini, Parakeet pinned to one exact model revision."""
from pathlib import Path

from jarvis.config import load_config
from jarvis.models import PARAKEET_REV, groups

SRC = Path(__file__).resolve().parent.parent / "src" / "jarvis"


def test_no_gemini_anywhere():
    hits = [str(p.relative_to(SRC)) for p in SRC.rglob("*")
            if p.is_file() and p.suffix in {".py", ".js", ".html", ".css", ".yaml"}
            and ("gemini" in p.read_text(errors="ignore").lower() or "generativelanguage" in p.read_text(errors="ignore"))]
    assert hits == []
    assert not (SRC / "voice" / "live.py").exists()
    assert "google-genai" not in (SRC.parent.parent / "pyproject.toml").read_text()


def test_hearing_is_parakeet_pinned_to_one_revision():
    assert load_config().get("voice.stt.model") == "parakeet"
    ears = next(g for g in groups("parakeet") if g.key == "ears")
    parakeet = [a for a in ears.assets if a.name.startswith("parakeet-redux/")]
    assert {a.name.split("/")[1] for a in parakeet} >= {"config.json", "model.safetensors", "tokenizer.json"}
    assert all(f"/resolve/{PARAKEET_REV}/" in a.urls[0] for a in parakeet)
    assert not any("whisper" in a.name for a in ears.assets)        # no 500 MB Whisper download any more


def test_the_heavy_natural_voice_is_gone_and_old_choices_fall_back_to_jarvis(tmp_path):
    from jarvis.models import ModelManager
    from jarvis.voice.tts import RETIRED_VOICES, VOICE_PRESETS

    assert not (SRC / "voice" / "qwen_tts.py").exists()
    assert load_config().get("voice.tts.voice") in VOICE_PRESETS
    assert not any(g.key == "human" for g in groups("parakeet"))
    assert "butler" in RETIRED_VOICES and "butler" not in VOICE_PRESETS
    # an old 1.7 GB model and an old Whisper model left behind by an earlier version are cleared away
    for d in ("qwen3-tts-0.6b-base-4bit", "whisper-small.en"):
        (tmp_path / d).mkdir()
        (tmp_path / d / "model.bin").write_bytes(b"x")
    removed = ModelManager(tmp_path, "parakeet").prune()
    assert set(removed) == {"qwen3-tts-0.6b-base-4bit", "whisper-small.en"}

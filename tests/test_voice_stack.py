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


def test_the_voice_is_phonon_edwin_by_default_with_six_british_voices_pinned():
    from jarvis.models import PHONON_REV, PHONON_VOICES_REV
    from jarvis.voice.voices import DEFAULT_VOICE, VOICES, voice_key

    assert DEFAULT_VOICE == "edwin" and load_config().get("voice.tts.voice") == "edwin"
    assert [v["name"] for v in VOICES.values()] == ["Edwin", "Hugh", "Alfie", "Spencer", "Toby", "Teddy"]
    voice = next(g for g in groups("parakeet") if g.key == "voice")
    names = {a.name for a in voice.assets}
    assert {"phonon/model/model.safetensors", "phonon/voices/voices.jsonl"} <= names
    assert {f"phonon/voices/voices/{v['id']}.safetensors" for v in VOICES.values()} <= names
    for a in voice.assets:
        rev = PHONON_REV if a.name.startswith("phonon/model/") else PHONON_VOICES_REV
        assert f"/resolve/{rev}/" in a.urls[0]
    assert sum(a.size for a in voice.assets) < 110_000_000          # about 105 MB, against Kokoro's 354 MB
    # whatever an earlier version saved (Kokoro, Qwen, an Apple voice) becomes Edwin
    for old in ("jarvis", "lewis", "butler", "bm_george", "Daniel", "", None):
        assert voice_key(old) == "edwin"
    assert voice_key("Teddy") == "teddy"


def test_what_earlier_versions_downloaded_is_cleared_away(tmp_path):
    from jarvis.models import ModelManager

    assert not (SRC / "voice" / "qwen_tts.py").exists()
    assert not any(g.key == "human" for g in groups("parakeet"))
    for d in ("qwen3-tts-0.6b-base-4bit", "whisper-small.en"):
        (tmp_path / d).mkdir()
        (tmp_path / d / "model.bin").write_bytes(b"x")
    for f in ("kokoro-v1.0.onnx", "voices-v1.0.bin"):
        (tmp_path / f).write_bytes(b"x")
    removed = ModelManager(tmp_path, "parakeet").prune()
    assert set(removed) == {"qwen3-tts-0.6b-base-4bit", "whisper-small.en", "kokoro-v1.0.onnx", "voices-v1.0.bin"}


def test_an_old_config_keeps_working(tmp_path):
    from jarvis.config import _retire_voices

    data = {"voice": {"tts": {"backend": "kokoro-onnx", "voice": "butler"}}}
    _retire_voices(data)
    assert data["voice"]["tts"] == {"backend": "auto", "voice": "edwin"}

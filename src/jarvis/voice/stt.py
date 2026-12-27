"""Speech-to-text, on this Mac.

Apple Silicon: Parakeet (NVIDIA's recogniser, in Moondream's compact "Redux" form, 178 MB) on the GPU
through MLX: about a tenth of a second for a sentence, at least as accurate as Whisper. Whisper
(faster-whisper on the CPU, or mlx-whisper) remains the fallback.
"""
from __future__ import annotations

import logging
import platform
import re
import threading
import time

import numpy as np

log = logging.getLogger("jarvis.stt")

MLX_REPOS = {
    "large-v3-turbo": "mlx-community/whisper-large-v3-turbo",
    "turbo": "mlx-community/whisper-large-v3-turbo",
    "large-v3": "mlx-community/whisper-large-v3-mlx",
    "medium.en": "mlx-community/whisper-medium.en-mlx",
    "small.en": "mlx-community/whisper-small.en-mlx",
    "base.en": "mlx-community/whisper-base.en-mlx",
    "tiny.en": "mlx-community/whisper-tiny.en-mlx",
}

# Whisper's favourite hallucinations on silence / noise
HALLUCINATIONS = {
    "thank you.", "thanks for watching!", "thank you for watching.", "you", "bye.", ".",
    "thanks for watching.", "subtitles by the amara.org community", "",
}


# Parakeet: the files live in <models>/parakeet-redux (jarvis/models.py downloads them, pinned).
PARAKEET_DIR = "parakeet-redux"


def is_parakeet(model: str | None) -> bool:
    return str(model or "").lower().startswith("parakeet")


def is_apple_silicon() -> bool:
    return platform.system() == "Darwin" and platform.machine() == "arm64"


class Transcriber:
    def __init__(self, backend: str = "auto", model: str = "small.en", language: str = "en",
                 vocabulary: list[str] | None = None, models_dir=None, device: str = "auto") -> None:
        self.models_dir = models_dir
        self.device = device            # auto (GPU on Apple Silicon when it works) | mps | cpu
        self.device_used = "cpu"
        self.backend = backend
        self.model_name = model
        self.language = language or None
        # words he's often asked about, so the recogniser expects them ("inbox", not "emboss")
        self.prompt = ", ".join(["Jarvis"] + [v for v in (vocabulary or []) if v] + VOCABULARY) + "."
        self._impl = None
        self._lock = threading.Lock()
        self._busy = threading.Lock()   # one transcription at a time: the Mac's mic and a phone can overlap
        self.name = "none"

    def load(self) -> str:
        with self._lock:
            if self._impl is not None:
                return self.name
            local = self._local_model()
            if self.backend != "auto":
                order = [self.backend]
            elif is_parakeet(self.model_name):
                order = (["parakeet"] if is_apple_silicon() else []) + ["faster-whisper"]
            else:
                order = ["faster-whisper"] if local else (["mlx", "faster-whisper"] if is_apple_silicon() else ["faster-whisper"])
            for name in order:
                try:
                    if name == "parakeet":
                        self._impl = ("parakeet", self._parakeet())
                    elif name == "mlx":
                        import mlx_whisper  # noqa: F401

                        repo = MLX_REPOS.get(self.model_name, self.model_name)
                        self._impl = ("mlx", repo)
                    elif name == "faster-whisper":
                        from faster_whisper import WhisperModel

                        size = local or ("small.en" if is_parakeet(self.model_name) else self.model_name)
                        if not local and not is_apple_silicon() and size.startswith("large"):
                            size = "small.en" if (self.language or "en") == "en" else "small"
                        import os

                        threads = max(2, min(8, (os.cpu_count() or 4) - 2))
                        self._impl = ("fw", self._whisper(WhisperModel, size, threads))
                    self.name = name
                    break
                except Exception as exc:
                    log.warning("STT backend %s unavailable: %s", name, exc)
            if self._impl is None:
                raise RuntimeError("No speech-to-text backend available. pip install 'jarvis-mac[voice,apple]'")
            log.info("STT backend: %s", self.name)
            return self.name

    def _parakeet(self):
        """Parakeet from its downloaded folder, proven on a second of silence before it's trusted."""
        from pathlib import Path

        import mlx.core as mx
        from mlx_audio.stt import load as load_stt

        if self.models_dir is None or not (Path(self.models_dir) / PARAKEET_DIR / "model.safetensors").exists():
            raise RuntimeError("Parakeet isn't downloaded yet")
        model = load_stt(str(Path(self.models_dir) / PARAKEET_DIR))
        model.generate(mx.array(np.zeros(16000, dtype=np.float32)))
        self.device_used = "gpu"
        return model

    def _whisper(self, WhisperModel, size: str, threads: int):
        """On Apple Silicon, the GPU (CTranslate2's Metal backend) when it works here, else the CPU."""
        # the GPU only for models the ears lab found accurate there (large-v3-turbo came out garbled)
        gpu_ok = self.device == "mps" or self.model_name in GPU_PROVEN
        if self.device in ("auto", "mps") and gpu_ok and is_apple_silicon():
            try:
                m = WhisperModel(size, device="mps", compute_type="float16")
                list(m.transcribe(np.zeros(16000, np.float32), language="en")[0])   # proves it runs
                self.device_used = "gpu"
                return m
            except Exception as exc:
                log.info("speech recognition on the GPU unavailable (%s): using the CPU", exc)
        self.device_used = "cpu"
        return WhisperModel(size, device="cpu", compute_type="int8", cpu_threads=threads)

    def _local_model(self) -> str | None:
        if self.models_dir is None:
            return None
        from pathlib import Path

        d = Path(self.models_dir) / f"whisper-{self.model_name}"
        return str(d) if (d / "model.bin").exists() else None

    def warmup(self) -> None:
        try:
            self.transcribe(np.zeros(16000, dtype=np.float32))
        except Exception as exc:  # pragma: no cover
            log.warning("STT warmup failed: %s", exc)

    last_confidence: float | None = None    # of the latest transcript (see _confidence)

    def transcribe(self, audio: np.ndarray) -> str:
        self.load()
        with self._busy:
            return self._transcribe(audio)

    def _transcribe(self, audio: np.ndarray) -> str:
        t0 = time.perf_counter()
        kind, impl = self._impl  # type: ignore[misc]
        if kind == "parakeet":
            import mlx.core as mx

            result = impl.generate(mx.array(np.asarray(audio, dtype=np.float32)))
            text = getattr(result, "text", "") or ""
            self.last_confidence = None     # Parakeet doesn't report one; it doesn't invent words on silence
        elif kind == "mlx":
            import mlx_whisper

            result = mlx_whisper.transcribe(
                audio, path_or_hf_repo=impl, language=self.language,
                initial_prompt=self.prompt, condition_on_previous_text=False, fp16=True,
            )
            segs = result.get("segments")
            kept = [sg for sg in segs or [] if _real(sg.get("no_speech_prob"), sg.get("avg_logprob"))]
            text = " ".join(str(sg.get("text", "")) for sg in kept) if segs else result.get("text", "")
            self.last_confidence = _confidence([sg.get("avg_logprob") for sg in kept])
        else:
            segments, _ = impl.transcribe(
                # on the GPU there's time for a more careful search (three candidate readings, not one)
                audio, language=self.language, beam_size=3 if self.device_used == "gpu" else 1,
                # the audio is already trimmed to your speech: skip the extra VAD pass on short turns
                vad_filter=len(audio) > 16000 * 20, without_timestamps=True,
                initial_prompt=self.prompt, condition_on_previous_text=False,
            )
            kept = [s for s in segments if _real(getattr(s, "no_speech_prob", None), getattr(s, "avg_logprob", None))]
            text = " ".join(s.text for s in kept)
            self.last_confidence = _confidence([getattr(s, "avg_logprob", None) for s in kept])
        text = clean_transcript(text)
        log.info("STT %.0f ms: %r", (time.perf_counter() - t0) * 1000, text)
        return text


def _confidence(logprobs: list) -> float | None:
    """How sure the recogniser was (its average per-token log-probability; below about -0.8 it was
    guessing). None when it didn't say."""
    vals = [float(v) for v in logprobs if v is not None]
    return sum(vals) / len(vals) if vals else None


def _real(no_speech_prob, avg_logprob) -> bool:
    """Whisper's own test for 'there was no speech here, the words are invented' (as in its
    reference decoder): likely silence and low confidence. Noise, a fan, a door, a distant TV."""
    try:
        return not (float(no_speech_prob) > 0.6 and float(avg_logprob) < -1.0)
    except (TypeError, ValueError):
        return True


def clean_transcript(text: str) -> str:
    text = re.sub(r"\s+", " ", text or "").strip()
    if text.lower() in HALLUCINATIONS:
        return ""
    return text


GPU_PROVEN = {"tiny.en", "base.en", "small.en"}      # scripts/ears_lab.py: same accuracy, 2.4x faster
VOCABULARY = ["WhatsApp", "inbox", "email", "Mailspring", "calendar", "reminder", "Spotify"]

WAKE_PATTERN = re.compile(r"\b(hey|hi|ok|okay|yo)?[\s,]*(jarvis|jarvi|javis|jervis|jarvas)\b[\s,.!?]*", re.IGNORECASE)


def strip_wake_phrase(text: str) -> tuple[bool, str]:
    """('hey jarvis, what time is it') -> (True, 'what time is it')"""
    m = WAKE_PATTERN.search(text)
    if not m:
        return False, text
    rest = (text[:m.start()] + " " + text[m.end():]).strip(" ,.")
    return True, rest

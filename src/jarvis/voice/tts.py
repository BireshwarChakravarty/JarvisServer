"""Text-to-speech with a pipelined, interruptible speaker.

Backends, best first:
  kokoro-mlx   Kokoro-82M on Apple Silicon GPU via mlx-audio (voice: bm_george — British male)
  kokoro-onnx  Kokoro-82M on CPU via onnxruntime (any Mac)
  say          macOS built-in voices (Daniel), zero install

Sentence N+1 is synthesised while sentence N plays, so long answers flow without gaps,
and stop() silences JARVIS instantly when you interrupt him.
"""
from __future__ import annotations

import asyncio
import logging
import os
import queue
import shutil
import subprocess
import tempfile
import threading
import time
import wave
from pathlib import Path

import numpy as np

from jarvis.events import bus
from jarvis.voice.text import speech_form

log = logging.getLogger("jarvis.tts")

KOKORO_ONNX_URLS = {
    "kokoro-v1.0.onnx": "https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0/kokoro-v1.0.onnx",
    "voices-v1.0.bin": "https://github.com/thewh1teagle/kokoro-onnx/releases/download/model-files-v1.0/voices-v1.0.bin",
}


# Kokoro voice presets. A spec is one voice ("bm_george") or a weighted blend of style vectors
# ("bm_george:0.55,bm_fable:0.45"); blending averages the voices' timbre and delivery.
# Voices earlier versions offered (Qwen3-TTS, removed in Build 1: 1.7 GB and slower than real time on
# many Macs). Anyone who chose one hears the JARVIS preset instead.
RETIRED_VOICES = {"butler", "gentleman", "friday", "friday_calm"}

VOICE_PRESETS = {
    "jarvis": {"spec": "bm_george:0.5,bm_fable:0.5", "speed": 0.94,
               "label": "JARVIS", "about": "Calm, dry British butler"},
    "lewis": {"spec": "bm_lewis", "speed": 1.0, "label": "Lewis", "about": "Deeper British male"},
}


def parse_voice_spec(spec: str) -> list[tuple[str, float]]:
    """'bm_george:0.55,bm_fable:0.45' -> [('bm_george', .55), ('bm_fable', .45)] (weights normalised)."""
    spec = VOICE_PRESETS.get(spec, {}).get("spec", spec)
    parts = []
    for item in spec.replace("+", ",").split(","):
        item = item.strip()
        if not item:
            continue
        name, _, w = item.partition(":")
        parts.append((name.strip(), float(w) if w else 1.0))
    total = sum(w for _, w in parts) or 1.0
    return [(n, w / total) for n, w in parts]


class TTSBackend:
    name = "base"
    sample_rate = 24000

    def synth(self, text: str) -> np.ndarray:  # float32 mono in [-1, 1]
        raise NotImplementedError


class KokoroMLX(TTSBackend):
    name = "kokoro-mlx"

    def __init__(self, voice: str, speed: float) -> None:
        from mlx_audio.tts.utils import load_model

        self.voice, self.speed = parse_voice_spec(voice)[0][0], speed   # MLX takes one voice, not a blend
        self.lang = "b" if self.voice.startswith("b") else "a"
        self.model = load_model("mlx-community/Kokoro-82M-bf16")

    def synth(self, text: str) -> np.ndarray:
        chunks = []
        try:
            results = self.model.generate(text=text, voice=self.voice, speed=self.speed, lang_code=self.lang)
        except TypeError:
            results = self.model.generate(text=text, voice=self.voice, speed=self.speed)
        for r in results:
            chunks.append(np.asarray(r.audio, dtype=np.float32).reshape(-1))
            sr = getattr(r, "sample_rate", None)
            if sr:
                self.sample_rate = int(sr)
        return np.concatenate(chunks) if chunks else np.zeros(1, dtype=np.float32)


class KokoroONNX(TTSBackend):
    name = "kokoro-onnx"

    def __init__(self, voice: str, speed: float, models_dir: Path) -> None:
        from kokoro_onnx import Kokoro

        paths = {}
        for fname, url in KOKORO_ONNX_URLS.items():
            path = models_dir / fname
            if not path.exists():
                log.info("downloading %s …", fname)
                _download(url, path)
            paths[fname] = path
        self.kokoro = Kokoro(str(paths["kokoro-v1.0.onnx"]), str(paths["voices-v1.0.bin"]))
        self.speed = speed
        self.set_voice(voice)

    def set_voice(self, voice: str) -> None:
        parts = parse_voice_spec(voice)
        missing = [n for n, _ in parts if n not in self.kokoro.voices]
        if missing or not parts:
            log.warning("unknown Kokoro voice %s; using bm_george", missing or voice)
            parts = [("bm_george", 1.0)]
        self.voice = voice
        self.style = sum(self.kokoro.get_voice_style(n) * w for n, w in parts).astype(np.float32)
        self.lang = "en-gb" if parts[0][0].startswith("b") else "en-us"

    def synth(self, text: str) -> np.ndarray:
        samples, sr = self.kokoro.create(text, voice=self.style, speed=self.speed, lang=self.lang)
        self.sample_rate = int(sr)
        return np.asarray(samples, dtype=np.float32)


class MacSay(TTSBackend):
    name = "say"
    sample_rate = 22050

    def __init__(self, voice: str, speed: float) -> None:
        if not shutil.which("say"):
            raise RuntimeError("`say` not found")
        self.voice = best_mac_voice() if voice in (None, "", "auto") else voice
        self.rate = int(180 * speed)

    def synth(self, text: str) -> np.ndarray:
        fd, path = tempfile.mkstemp(suffix=".wav")
        os.close(fd)
        try:
            cmd = ["say", "-r", str(self.rate), "-o", path, "--file-format=WAVE",
                   f"--data-format=LEI16@{self.sample_rate}", text]
            if self.voice:
                cmd[1:1] = ["-v", self.voice]
            proc = subprocess.run(cmd, capture_output=True, text=True)
            if proc.returncode != 0 and self.voice:  # voice not installed → system default
                cmd = [c for c in cmd if c not in ("-v", self.voice)]
                subprocess.run(cmd, check=True, capture_output=True)
            with wave.open(path, "rb") as wf:
                raw = wf.readframes(wf.getnframes())
                self.sample_rate = wf.getframerate()
            return np.frombuffer(raw, dtype=np.int16).astype(np.float32) / 32768.0
        finally:
            Path(path).unlink(missing_ok=True)


# Apple's downloadable neural voices sound far better than the compact defaults.
# Best British male first. (System Settings > Accessibility > Spoken Content > Manage Voices.)
MAC_VOICE_PREFERENCE = ["Jamie (Premium)", "Jamie (Enhanced)", "Daniel (Premium)", "Daniel (Enhanced)",
                        "Oliver (Premium)", "Oliver (Enhanced)", "Arthur (Premium)", "Arthur (Enhanced)",
                        "Jamie", "Daniel", "Oliver", "Arthur"]


def mac_voices() -> list[dict]:
    """Installed `say` voices: [{'name', 'lang'}]."""
    if not shutil.which("say"):
        return []
    try:
        out = subprocess.run(["say", "-v", "?"], capture_output=True, text=True, timeout=10).stdout
    except Exception:
        return []
    import re
    voices = []
    for line in out.splitlines():
        m = re.match(r"^(.+?)\s{2,}([a-z]{2}[_-][A-Z]{2})\s+#", line)
        if m:
            voices.append({"name": m.group(1).strip(), "lang": m.group(2).replace("-", "_")})
    return voices


def best_mac_voice(installed: list[dict] | None = None) -> str:
    names = {v["name"] for v in (installed if installed is not None else mac_voices())}
    return next((v for v in MAC_VOICE_PREFERENCE if v in names), "Daniel")


class SilentTTS(TTSBackend):
    """Used in tests / headless mode: no audio, just events."""
    name = "silent"

    def synth(self, text: str) -> np.ndarray:
        return np.zeros(int(self.sample_rate * min(0.05 * len(text.split()), 0.2)), dtype=np.float32)


def _download(urls: str | list[str], dest: Path) -> None:
    """Download to dest atomically, trying each mirror in turn."""
    import httpx

    last: Exception | None = None
    for url in [urls] if isinstance(urls, str) else urls:
        tmp = dest.with_suffix(dest.suffix + ".part")
        try:
            with httpx.stream("GET", url, follow_redirects=True, timeout=httpx.Timeout(30, read=120)) as r:
                r.raise_for_status()
                with open(tmp, "wb") as fh:
                    fh.writelines(r.iter_bytes(1 << 20))
            tmp.rename(dest)
            return
        except Exception as exc:
            last = exc
            tmp.unlink(missing_ok=True)
            log.warning("download failed from %s: %s", url, exc)
    raise RuntimeError(f"couldn't download {dest.name}: {last}")


def make_backend(kind: str, voice: str, speed: float, say_voice: str, models_dir: Path) -> TTSBackend:
    if kind == "silent":
        return SilentTTS()
    voice = voice or "jarvis"
    if voice in RETIRED_VOICES:
        voice = "jarvis"
    speed = float(speed or 1.0) * VOICE_PRESETS.get(voice, {}).get("speed", 1.0)   # presets carry their own pace
    order = [kind] if kind != "auto" else ["kokoro-onnx", "say"]
    if kind == "auto" and not (models_dir / "kokoro-v1.0.onnx").exists():
        order = ["say", "kokoro-onnx"]  # don't block on a 300 MB download; setup fetches it
    for name in order:
        try:
            if name == "kokoro-mlx":
                return KokoroMLX(voice, speed)
            if name == "kokoro-onnx":
                return KokoroONNX(voice, speed, models_dir)
            if name == "say":
                return MacSay(say_voice, speed)
        except Exception as exc:
            log.warning("TTS backend %s unavailable: %s", name, exc)
    log.warning("No TTS backend available — running silent")
    return SilentTTS()


def breath_after(text: str) -> float:
    """The pause a person leaves after a phrase: longer after a full stop than after a comma."""
    t = text.rstrip().rstrip("\"')]")
    if t.endswith("?"):
        return 0.32
    if t.endswith((".", "!", "…")):
        return 0.26
    if t.endswith((",", ";", ":")):
        return 0.12
    return 0.08


def shape_audio(audio: np.ndarray, sr: int, pause: float) -> np.ndarray:
    """Clip-safe, 6 ms fades so chunk joins never click, then the breath that follows the phrase."""
    a = np.clip(np.asarray(audio, dtype=np.float32), -1, 1).copy()
    f = min(int(sr * 0.006), len(a) // 2)
    if f > 0:
        ramp = np.linspace(0, 1, f, dtype=np.float32)
        a[:f] *= ramp
        a[-f:] *= ramp[::-1]
    return np.concatenate([a, np.zeros(int(sr * pause), dtype=np.float32)])


class _Feed:
    """Audio for one passage, arriving while it is generated (streaming voices). Iterating yields each
    chunk, or None every 50 ms while waiting, so a player can still notice a stop."""

    _END = object()

    def __init__(self) -> None:
        self._q: queue.Queue = queue.Queue()

    def put(self, chunk: np.ndarray) -> None:
        self._q.put(np.asarray(chunk, dtype=np.float32).reshape(-1))

    def close(self) -> None:
        self._q.put(self._END)

    def __iter__(self):
        while True:
            try:
                item = self._q.get(timeout=0.05)
            except queue.Empty:
                yield None
                continue
            if item is self._END:
                return
            yield item


# ═══════════════════════════════ the speaker ═════════════════════════════════
class Speaker:
    def __init__(self, backend: TTSBackend, output_device: str | None = None) -> None:
        self.backend = backend
        self.output_device = output_device
        self._text_q: queue.Queue = queue.Queue()
        self._audio_q: queue.Queue = queue.Queue(maxsize=3)
        self._gen = 0  # bumping this invalidates everything queued
        self._pending = 0
        self._pending_lock = threading.Lock()
        self._idle = threading.Event()
        self._idle.set()
        self._stop_play = threading.Event()
        self._playing = threading.Event()
        self._threads: list[threading.Thread] = []
        self._sd = None
        try:
            import sounddevice as sd

            self._sd = sd
        except Exception:
            log.info("sounddevice not available — audio playback disabled")

    def start(self) -> None:
        for target in (self._synth_worker, self._play_worker):
            t = threading.Thread(target=target, daemon=True, name=target.__name__)
            t.start()
            self._threads.append(t)

    # ── public ───────────────────────────────────────────────────────────
    @property
    def speaking(self) -> bool:
        return not self._idle.is_set()

    current_text = ""
    quiet_since = 0.0           # when he last fell silent (monotonic): his echo can only follow closely
    # jarvis.voice.apple_io.VoiceIO: when running, his voice and chimes play through the same engine
    # as the microphone, so macOS can cancel them out of what the mic hears.
    voiceio = None
    # Where his voice goes. None: this Mac's speakers. Otherwise a callable(audio, sample_rate, text)
    # that sends it somewhere else (the iPhone you spoke from) and returns False if it couldn't.
    route = None

    _cache: dict = {}
    gain = 1.0                  # how loudly he speaks: softer late at night (set by the orchestrator)
    turn_mark: float | None = None   # when you stopped talking (monotonic), for measuring his reply time

    def prepare(self, texts: list[str]) -> None:
        """Synthesise short phrases ahead of time (in the background) so they play instantly."""
        def work():
            for t in texts:
                if t in self._cache:
                    continue
                try:
                    render = getattr(self.backend, "synth_later", self.backend.synth)   # never ahead of live speech
                    self._cache = {**self._cache, t: render(speech_form(t))}
                except Exception as exc:
                    log.debug("couldn't pre-render %r: %s", t, exc)
        threading.Thread(target=work, daemon=True, name="tts-prepare").start()

    def say_now(self, text: str) -> bool:
        """Play a pre-rendered phrase at once (no synthesis delay). False if it isn't ready."""
        audio = self._cache.get(text)
        if audio is None:
            return False
        self._remember_said(text)
        with self._pending_lock:
            self._pending += 1
            self._idle.clear()
            gen = self._gen
        try:
            self._audio_q.put_nowait((gen, text, audio, self.backend.sample_rate, 1))
        except queue.Full:          # mid-answer with phrases queued: never block the event loop
            self._done_one(gen)
            return False
        return True

    def stream_external(self, sr: int) -> _Feed:
        """A passage whose audio comes from elsewhere (a paired phone), played like his own: through the echo
        canceller, stoppable, with the reactor following it. Put float chunks in; close() when done."""
        feed = _Feed()
        with self._pending_lock:
            self._pending += 1
            self._idle.clear()
            gen = self._gen
        try:
            self._audio_q.put_nowait((gen, "", feed, sr, 1))
        except queue.Full:
            self._done_one(gen)
        return feed

    def saying(self, word: str) -> bool:
        """Is the phrase playing right now saying `word`? (Used to ignore his own voice.)"""
        return word.lower() in (self.current_text or "").lower()

    def heard_recently(self, within: float = 20.0) -> list[str]:
        """What he has said in the last `within` seconds (to recognise his own voice in the mic)."""
        now = time.monotonic()
        return [t for at, t in list(getattr(self, "recent", [])) if now - at <= within]

    def _remember_said(self, text: str) -> None:
        import collections

        if not hasattr(self, "recent"):
            self.recent = collections.deque(maxlen=8)
        self.recent.append((time.monotonic(), text))

    def enqueue(self, text: str) -> None:
        text = text.strip()
        if not text:
            return
        self._remember_said(text)
        with self._pending_lock:
            self._pending += 1
            self._idle.clear()
            gen = self._gen
        self._text_q.put((gen, text))

    async def say(self, text: str) -> None:
        self.enqueue(text)

    async def wait_done(self, timeout: float | None = None) -> None:
        await asyncio.to_thread(self._idle.wait, timeout)

    def stop(self) -> None:
        """Interrupt immediately and drop anything queued."""
        with self._pending_lock:
            self._gen += 1
        self._stop_play.set()
        for q in (self._text_q, self._audio_q):
            while True:
                try:
                    q.get_nowait()
                except queue.Empty:
                    break
        with self._pending_lock:
            self._pending = 0
            self.quiet_since = time.monotonic()
            self._idle.set()
        bus.emit("level", source="tts", value=0.0)

    def close(self) -> None:
        """Stop and let both worker threads exit (a replaced speaker mustn't linger)."""
        self.stop()
        self._closed = True
        self._text_q.put((None, None))
        self._audio_q.put((None, None, None, None, None))

    def play_tone(self, kind: str = "wake") -> None:
        """Short UI chimes, synthesised on the fly."""
        if self._sd is None and not (self.voiceio is not None and self.voiceio.running):
            return
        sr = 24000
        specs = {
            "wake": [(880, 0.07), (1320, 0.09)],
            "done": [(1320, 0.06), (990, 0.08)],
            "error": [(440, 0.12), (330, 0.16)],
            "boot": [(523, 0.08), (659, 0.08), (784, 0.08), (1047, 0.16)],
        }
        parts = []
        for freq, dur in specs.get(kind, specs["wake"]):
            t = np.linspace(0, dur, int(sr * dur), endpoint=False)
            env = np.minimum(1, np.minimum(t / 0.01, (dur - t) / 0.03))
            parts.append(0.18 * np.sin(2 * np.pi * freq * t) * env)
        tone = np.concatenate(parts).astype(np.float32)
        vio = self.voiceio
        if vio is not None and vio.running:
            # through the echo canceller, so the mic doesn't take the chime for you speaking
            threading.Thread(target=self._tone_via, args=(vio, tone, sr), daemon=True, name="tone").start()
            return
        try:
            self._sd.play(tone, sr, device=self._device_index())
        except Exception:
            pass

    @staticmethod
    def _tone_via(vio, tone, sr) -> None:
        try:
            vio.play(tone, sr, should_stop=lambda: False)
        except Exception as exc:
            log.debug("chime via voice processing failed: %s", exc)

    # ── workers ──────────────────────────────────────────────────────────
    def _done_one(self, gen: int | None = None) -> None:
        with self._pending_lock:
            if gen is not None and gen != self._gen:
                return      # stop() already wrote this one off; counting it again would end what's queued now
            self._pending = max(0, self._pending - 1)
            if self._pending == 0:
                self.quiet_since = time.monotonic()
                self._idle.set()
                bus.emit("level", source="tts", value=0.0)

    # Kokoro's prosody is best on phrase-sized input (~100-200 tokens): one sentence at a time
    # restarts the intonation every few words. The first sentence still goes alone so JARVIS starts
    # talking at once; whatever has queued up behind it while it was being voiced is merged.
    PHRASE_CHARS = 220
    # A streaming voice starts playing within a fraction of a second whatever the length, so it takes
    # everything that's waiting as one passage: the intonation then carries across sentences, the way
    # a person's does, instead of starting afresh at every full stop.
    PASSAGE_CHARS = 480

    def _take_phrase(self, gen: int, text: str, limit: int | None = None) -> tuple[str, int]:
        limit = limit or self.PHRASE_CHARS
        parts, n = [text], 1
        while sum(len(p) for p in parts) < limit:
            try:
                g, nxt = self._text_q.get_nowait()
            except queue.Empty:
                break
            if g != gen:
                continue  # stale (interrupted); _gen moved on
            if sum(len(p) for p in parts) + len(nxt) > limit * 1.4:
                self._text_q.queue.appendleft((g, nxt))  # too long to merge: keep it for next time
                break
            parts.append(nxt)
            n += 1
        return " ".join(parts), n

    def _synth_worker(self) -> None:
        while True:
            gen, text = self._text_q.get()
            if getattr(self, "_closed", False):
                return
            if gen != self._gen:
                continue
            count = 1
            if getattr(self.backend, "streams", False):
                text, count = self._take_phrase(gen, text, self.PASSAGE_CHARS)
                self._stream_passage(gen, text, count)
                continue
            if self._playing.is_set() or not self._audio_q.empty():   # merging can't delay the start
                text, count = self._take_phrase(gen, text)
            try:
                t0 = time.perf_counter()
                audio = self.backend.synth(speech_form(text))
                log.debug("synth %.0f ms for %d chars", (time.perf_counter() - t0) * 1000, len(text))
            except Exception as exc:
                log.error("TTS failed: %s", exc)
                for _ in range(count):
                    self._done_one(gen)
                continue
            if gen != self._gen:
                continue
            self._audio_q.put((gen, text, audio, self.backend.sample_rate, count))

    def _stream_passage(self, gen: int, text: str, count: int) -> None:
        """Generate a passage chunk by chunk, handing each to the player as soon as it exists."""
        feed = _Feed()
        self._audio_q.put((gen, text, feed, self.backend.sample_rate, count))
        t0 = time.perf_counter()
        stream = None
        try:
            stream = self.backend.synth_stream(speech_form(text))
            for chunk in stream:
                if gen != self._gen or getattr(self, "_closed", False):
                    break                    # interrupted: stop generating at once
                feed.put(chunk)
            log.debug("streamed %d chars in %.0f ms", len(text), (time.perf_counter() - t0) * 1000)
        except Exception as exc:
            log.error("TTS failed: %s", exc)
        finally:
            if stream is not None and hasattr(stream, "close"):
                stream.close()
            feed.close()

    def _device_index(self):
        if not self.output_device or self._sd is None:
            return None
        from jarvis.voice.audio import _find_device

        return _find_device(self.output_device, "output")

    def _play_worker(self) -> None:
        while True:
            gen, text, audio, sr, count = self._audio_q.get()
            if getattr(self, "_closed", False):
                return
            if gen != self._gen:
                continue
            self._stop_play.clear()
            self._playing.set()
            self.current_text = text
            if isinstance(audio, _Feed):
                try:
                    self._play_feed(audio, sr, gen, text)
                except Exception as exc:
                    log.error("audio playback failed: %s", exc)
                    bus.emit("error", message=f"Audio output problem: {exc}")
                finally:
                    self._playing.clear()
                    self.current_text = ""
                    for _ in range(count):
                        self._done_one(gen)
                continue
            # duration lets the HUD pace subtitles to the actual audio, word for word
            bus.emit("speaking", text=text, duration=round(len(audio) / max(1, sr), 2))
            mark, self.turn_mark = self.turn_mark, None
            if mark and time.monotonic() - mark < 60:
                gap = time.monotonic() - mark
                log.info("first word %.2f s after you stopped (%s)", gap, self.backend.name)
                bus.emit("latency", seconds=round(gap, 2), voice=self.backend.name)
                self.latencies = (list(getattr(self, "latencies", [])) + [gap])[-50:]
            try:
                sink = self.route
                if sink is not None and self._send_elsewhere(sink, audio, sr, text, gen):
                    continue
                if self.gain != 1.0:
                    audio = np.asarray(audio, dtype=np.float32) * float(self.gain)
                self._play(audio, sr, gen, pause=breath_after(text))
            except Exception as exc:  # no output device, device unplugged … keep the worker alive
                log.error("audio playback failed: %s", exc)
                bus.emit("error", message=f"Audio output problem: {exc}")
            finally:
                self._playing.clear()
                self.current_text = ""
                for _ in range(count):
                    self._done_one(gen)

    def _note_first_word(self) -> None:
        mark, self.turn_mark = self.turn_mark, None
        if mark and time.monotonic() - mark < 60:
            gap = time.monotonic() - mark
            log.info("first word %.2f s after you stopped (%s)", gap, self.backend.name)
            bus.emit("latency", seconds=round(gap, 2), voice=self.backend.name)
            self.latencies = (list(getattr(self, "latencies", [])) + [gap])[-50:]

    def _head_start(self, text: str) -> float:
        """Seconds of speech to have in hand before the first sound, so the voice never runs dry.

        A voice generating at `rtf` (time taken / audio length) keeps up after a head start of
        T·(1 − 1/rtf) for a passage of T seconds. A small margin covers a busy moment on the Mac."""
        rtf = getattr(self.backend, "rtf", None)
        if not rtf:
            return 0.35
        seconds = max(1.0, len(text or "") / 15.0)                      # about fifteen characters a second
        rtf = float(rtf) * 1.15
        return float(min(6.0, max(0.35, seconds * (1 - 1 / rtf) + 0.2 if rtf > 1 else 0.35)))

    def _play_feed(self, feed: _Feed, sr: int, gen: int, text: str) -> None:
        """Play a passage that is still being generated, as one continuous stream."""
        stop = lambda: self._stop_play.is_set() or gen != self._gen
        gain = float(self.gain)
        fade = int(sr * 0.006)
        state = {"first": True}

        def chunks():
            for c in feed:
                if c is not None and len(c):
                    c = np.clip(c * gain, -1, 1)
                    if state["first"]:
                        state["first"] = False
                        f = min(fade, len(c) // 2)
                        if f > 0:
                            c[:f] *= np.linspace(0, 1, f, dtype=np.float32)
                        if text:      # subtitles are paced from an estimate (about fifteen characters a second)
                            bus.emit("speaking", text=text, duration=round(max(1.0, len(text) / 15.0), 2))
                        self._note_first_word()
                yield c

        pause = breath_after(text)
        sink = self.route
        if sink is not None:
            # the phone plays whole phrases: gather the passage, then send it
            audio = [c for c in chunks() if c is not None and not stop()]
            if stop():
                return
            whole = np.concatenate(audio) if audio else np.zeros(1, np.float32)
            if self._send_elsewhere(sink, whole, sr, text, gen):
                return
            self._play(whole, sr, gen, pause=pause)
            return
        head = self._head_start(text)
        vio = self.voiceio
        if vio is not None and vio.running and hasattr(vio, "play_stream"):
            vio.play_stream(chunks(), sr, should_stop=stop, tail=pause, prebuffer=head,
                            on_level=lambda v: bus.emit("level", source="tts", value=min(1.0, v * 6)))
            return
        block = int(sr * 0.04)
        if self._sd is None:
            for c in chunks():          # headless: keep the timing, so the rest behaves the same
                if stop():
                    return
                if c is not None:
                    for i in range(0, len(c), block):
                        if stop():
                            return
                        bus.emit("level", source="tts", value=float(min(1.0, np.sqrt(np.mean(c[i:i + block] ** 2)) * 6)))
            return
        with self._sd.OutputStream(samplerate=sr, channels=1, dtype="float32",
                                   device=self._device_index(), blocksize=block) as stream:
            held: list = []              # the head start, before the first sound
            started = False
            for c in chunks():
                if stop():
                    return
                if c is None:
                    continue
                if not started:
                    held.append(c)
                    if sum(len(x) for x in held) < sr * head:
                        continue
                    c, held, started = np.concatenate(held), [], True
                for i in range(0, len(c), block):
                    if stop():
                        return
                    piece = c[i:i + block]
                    bus.emit("level", source="tts", value=min(1.0, float(np.sqrt(np.mean(piece ** 2))) * 6))
                    stream.write(piece.reshape(-1, 1))
            if held:                     # a passage shorter than the head start
                stream.write(np.concatenate(held).reshape(-1, 1))
            stream.write(np.zeros((int(sr * pause), 1), dtype=np.float32))
            try:
                lat = float(stream.latency)
            except Exception:
                lat = 0.0
            end = time.monotonic() + min(0.6, max(0.0, lat))
            while time.monotonic() < end and not stop():
                time.sleep(0.02)

    def _send_elsewhere(self, sink, audio: np.ndarray, sr: int, text: str, gen: int) -> bool:
        """Hand the phrase to another device, then keep time as if it were playing here, so
        'speaking', subtitles, barge-in and the reactor behave exactly the same."""
        shaped = shape_audio(audio, sr, breath_after(text))
        try:
            if not sink(shaped, sr, text):
                return False
        except Exception as exc:
            log.warning("couldn't send speech to the other device: %s", exc)
            return False
        block = int(sr * 0.04)
        start = time.monotonic()
        for n, i in enumerate(range(0, len(shaped), block)):
            if self._stop_play.is_set() or gen != self._gen:
                break
            chunk = shaped[i:i + block]
            bus.emit("level", source="tts", value=float(min(1.0, np.sqrt(np.mean(chunk ** 2)) * 6)) if len(chunk) else 0.0)
            wait = start + (n + 1) * 0.04 - time.monotonic()
            if wait > 0:
                time.sleep(wait)
        return True

    def _play(self, audio: np.ndarray, sr: int, gen: int, pause: float = 0.08) -> None:
        block = int(sr * 0.04)
        vio = self.voiceio
        if vio is not None and vio.running:
            try:
                vio.play(shape_audio(audio, sr, pause), sr,
                         should_stop=lambda: self._stop_play.is_set() or gen != self._gen,
                         on_level=lambda v: bus.emit("level", source="tts", value=min(1.0, v * 6)))
                return
            except Exception as exc:
                log.warning("voice-processing playback failed (%s); playing directly", exc)
        if self._sd is None:
            # headless: emulate playback time so the state machine behaves the same
            for i in range(0, len(audio), block):
                if self._stop_play.is_set() or gen != self._gen:
                    return
                chunk = audio[i:i + block]
                bus.emit("level", source="tts", value=float(min(1.0, np.sqrt(np.mean(chunk ** 2)) * 6)) if len(chunk) else 0.0)
            return
        audio = shape_audio(audio, sr, pause)
        with self._sd.OutputStream(samplerate=sr, channels=1, dtype="float32",
                                   device=self._device_index(), blocksize=block) as stream:
            for i in range(0, len(audio), block):
                if self._stop_play.is_set() or gen != self._gen:
                    break
                chunk = audio[i:i + block]
                rms = float(np.sqrt(np.mean(chunk ** 2))) if len(chunk) else 0.0
                bus.emit("level", source="tts", value=min(1.0, rms * 6))
                stream.write(chunk.reshape(-1, 1))
            else:
                # written isn't heard: the device (Bluetooth especially) is still playing the last of it.
                # Count that as speaking, or the mic takes his last words for you.
                try:
                    lat = float(stream.latency)
                except Exception:
                    lat = 0.0
                end = time.monotonic() + min(0.6, max(0.0, lat))
                while time.monotonic() < end and not self._stop_play.is_set() and gen == self._gen:
                    time.sleep(0.02)

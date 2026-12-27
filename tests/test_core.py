"""What must keep working, checked anywhere (no Mac needed): speech text, quick answers, pairing,
the HUD's local-only guard, and the default configuration."""
import datetime as dt
import random

from jarvis.config import load_config
from jarvis.core import quick
from jarvis.voice.text import SentenceSplitter, clean_for_speech


def test_sentences_are_spoken_as_soon_as_they_are_whole():
    s = SentenceSplitter()
    assert s.feed("One moment, sir. Your next meeting is at 14:30 with Dr. Patel. ") == [
        "One moment, sir.", "Your next meeting is at 14:30 with Dr. Patel."]
    assert s.flush() == []


def test_markdown_is_never_read_out():
    assert clean_for_speech("**Two** meetings: see [the agenda](https://x.y)").startswith("Two meetings: see the agenda")


def test_quick_answers_need_no_brain():
    now = dt.datetime(2026, 3, 14, 15, 30)
    t = quick.match("set a timer for five minutes", now=now, rng=random.Random(1))
    assert t.tool == "set_timer" and t.args["seconds"] == 300
    assert quick.match("pause the music", now=now).tool == "media_control"
    assert quick.match("turn the volume up", now=now).tool == "volume_step"
    assert quick.match("what's the weather", now=now) is None        # needs real work: goes to the brain


def test_a_phone_pairs_once_with_a_fresh_code(tmp_path):
    from jarvis.remote.devices import DeviceStore
    store = DeviceStore(tmp_path / "devices.json")
    code, _ = store.new_code()
    assert store.pair("wrong", "Phone") is None
    device, token = store.pair(code, "Phone")
    assert store.check(token) == device
    assert store.check("not-a-token") is None
    assert token not in (tmp_path / "devices.json").read_text()       # only a hash is stored


def test_the_hud_answers_only_its_own_pages():
    from jarvis.hud.guard import verdict
    ok = {"type": "websocket", "headers": [(b"host", b"127.0.0.1:7777"), (b"origin", b"http://127.0.0.1:7777")]}
    evil = {"type": "websocket", "headers": [(b"host", b"127.0.0.1:7777"), (b"origin", b"https://evil.example")]}
    rebind = {"type": "http", "method": "GET", "headers": [(b"host", b"evil.example:7777")]}
    assert verdict(ok) is None
    assert verdict(evil) is not None
    assert verdict(rebind) is not None


def test_default_configuration_loads():
    c = load_config()
    assert c.get("hud.host") == "127.0.0.1"                   # the HUD is never on the network
    assert c.get("app.companion") is False                    # the phone companion is opt-in
    assert c.get("safety.confirm_risky_actions") is True

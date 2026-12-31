"""The floating pill appears without activating JARVIS: activating him pulled you back to his window, even out
of another full-screen app into his own full-screen Space (reported after Build 2)."""
from jarvis.app import mini


class FakeNative:
    def __init__(self):
        self.calls = []

    def orderFrontRegardless(self):
        self.calls.append("front")

    def orderOut_(self, _):
        self.calls.append("out")

    def respondsToSelector_(self, _):
        return False

    def __getattr__(self, name):               # setLevel_, setCollectionBehavior_ … : accepted, recorded
        return lambda *a: self.calls.append(name)


class FakeWindow:
    def __init__(self):
        self.native = FakeNative()

    def show(self):
        raise AssertionError("pywebview's show() activates the whole app")

    def hide(self):
        raise AssertionError("not needed: ordered out natively")


class Cfg:
    def get(self, key, default=None):
        return {"app.mini_panel": True, "app.mini_hide_when_idle": True}.get(key, default)


def test_the_pill_shows_and_hides_without_activating_jarvis(monkeypatch):
    monkeypatch.setattr(mini, "_main", lambda fn: fn())
    p = mini.MiniPanel(Cfg(), "http://127.0.0.1/mini")
    p.window = FakeWindow()
    p.show()                     # you went to another app
    p.set_active(True)           # he's speaking
    assert p.visible and "front" in p.window.native.calls
    p.hide()                     # back in JARVIS
    assert not p.visible and p.window.native.calls[-1] == "out"

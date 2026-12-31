""""Netflix" finds the app called NFM; window tools and YouTube lookups behave (31 December log)."""
from jarvis.core import youtube
from jarvis.mac import apps

APPS = [{"name": "NFM", "display": "NFM", "bundle": "com.example.nfm-player", "path": "/Applications/NFM.app"},
        {"name": "Safari", "display": "Safari", "bundle": "com.apple.Safari", "path": "/Applications/Safari.app"},
        {"name": "Visual Studio Code", "display": "Code", "bundle": "com.microsoft.VSCode", "path": "/Applications/V.app"},
        {"name": "Flix Player", "display": "", "bundle": "com.example.netflix", "path": "/Applications/F.app"},
        {"name": "WhatsApp", "display": "WhatsApp", "bundle": "net.whatsapp.WhatsApp", "path": "/Applications/W.app"}]


def test_exact_names_display_names_and_spoken_aliases():
    assert apps.match("safari", APPS)[0]["name"] == "Safari"
    assert apps.match("Code", APPS)[0]["name"] == "Visual Studio Code"
    assert apps.match("vs code", APPS, apps.BUILTIN_ALIASES)[0]["name"] == "Visual Studio Code"
    assert apps.match("whats app", APPS)[0]["name"] == "WhatsApp"


def test_a_name_taught_by_the_user_wins():
    hit, _ = apps.match("Netflix", APPS, {"netflix": "NFM"})
    assert hit["name"] == "NFM"


def test_netflix_found_by_bundle_id_or_window_title_when_not_taught():
    hit, _ = apps.match("netflix", APPS)                                   # com.example.netflix
    assert hit["name"] == "Flix Player"
    pool = [a for a in APPS if a["name"] != "Flix Player"]
    hit, _ = apps.match("Netflix", pool, {}, [("NFM", "Netflix - Stranger Things")])
    assert hit["name"] == "NFM"


def test_unknown_names_come_back_with_suggestions_not_a_guess():
    hit, maybe = apps.match("Safary", APPS)
    assert hit is not None and hit["name"] == "Safari"                     # one letter off: fine
    hit, maybe = apps.match("Spotify", APPS)
    assert hit is None


def test_youtube_results_page_is_read_without_a_browser():
    html = ('<script>var ytInitialData = {"contents":{"x":[{"videoRenderer":{"videoId":"abcdefghijk",'
            '"title":{"runs":[{"text":"Launch event"}]},"ownerText":{"runs":[{"text":"Apple"}]},'
            '"lengthText":{"simpleText":"1:02:03"}}}]}};</script>')
    hits = youtube.parse(html)
    assert hits[0]["id"] == "abcdefghijk" and hits[0]["title"] == "Launch event"
    assert hits[0]["url"] == "https://www.youtube.com/watch?v=abcdefghijk"
    assert youtube.parse('junk "videoId":"zyxwvutsrqp" junk')[0]["id"] == "zyxwvutsrqp"


def test_window_tools_are_registered_with_what_they_do():
    import jarvis.tools.builtin  # noqa: F401
    from jarvis.tools.registry import registry

    for name in ("minimize_window", "restore_window", "close_window", "full_screen", "scroll_window",
                 "dismiss_notifications", "play_youtube", "app_name"):
        assert name in registry, name
    assert not registry.get("minimize_window").confirm

"""Clicks land on what was asked for, or not at all (the cases from the 31 December problem log)."""
from jarvis.mac.screen_elements import MIN_ACT_SCORE, Element, rank, scope


def el(role, label, x=10, y=10, w=40, h=20, app="Safari", source="ax"):
    return Element(f"e{label}", role, label, x, y, w, h, source=source, app=app)


def best(elements, query):
    hits = rank(elements, query, 3)
    return (hits[0][0].label, hits[0][1]) if hits else (None, 0)


def test_a_weak_partial_match_is_not_acted_on():
    els = [el("AXButton", "New Chat"), el("AXStaticText", "Internal - MIB")]
    label, s = best(els, "chat scroll arrow")
    assert s < MIN_ACT_SCORE, (label, s)          # 13:05: clicked New Chat for "scroll arrow"


def test_british_spelling_finds_the_minimize_button_and_the_app_name_scopes_the_search():
    pid, app, rest = scope("NFM minimise button", [(10, "Safari"), (42, "NFM"), (7, "Dock")])
    assert (pid, app) == (42, "NFM") and "nfm" not in rest
    els = [el("AXMenuBarItem", "NFM", app="NFM"), el("AXButton", "minimize button", app="NFM"),
           el("AXButton", "close button", app="NFM")]
    label, s = best(els, rest)
    assert label == "minimize button" and s >= MIN_ACT_SCORE     # 13:10: clicked the NFM menu


def test_the_dock_is_searched_for_dock_icons():
    pid, app, rest = scope("Netflix icon in the Dock", [(1, "System Settings"), (7, "Dock")])
    assert (pid, app) == (7, "Dock") and "dock" not in rest
    els = [el("AXDockItem", "NFM", app="Dock"), el("AXDockItem", "Netflix", app="Dock"), el("AXDockItem", "Safari", app="Dock")]
    assert best(els, rest)[0] == "Netflix"


def test_a_role_word_prefers_that_kind_of_thing():
    els = [el("AXTextField", "Address and search bar"), el("AXLink", "Launch video: the new MacBook"),
           el("AXStaticText", "Video Games")]
    assert best(els, "video link")[0] == "Launch video: the new MacBook"   # 13:11: focused the address bar


def test_garbled_or_one_word_overlaps_dont_reach_the_bar():
    els = [el("AXStaticText", "Clos Lgn Itm", source="text"), el("AXButton", "More videos")]
    assert best(els, "centre play button")[1] < MIN_ACT_SCORE                # 13:12: clicked More videos

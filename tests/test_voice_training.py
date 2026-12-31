"""Learning your voice: corrections come from what you read, anchored so they can't misfire (feature request)."""
from jarvis.voice import training


def test_phrases_include_the_commands_and_your_unusual_names():
    p = training.phrases(["Safari", "NFM", "Notes"], ["Internal - MIB", "Mum"])
    assert len(p) == 8 and p[0].startswith("Hey Jarvis")
    assert any("NFM" in x for x in p) and any("Internal - MIB" in x for x in p)
    assert any("Dock" in x for x in p)


def test_a_misheard_name_becomes_an_anchored_correction():
    fix = training.corrections("Hey Jarvis, what's new in Internal - MIB on WhatsApp?",
                               "Hey Jarvis, what's new in internal am I we on WhatsApp?")
    assert fix == {"internal am i we": "Internal MIB"}
    assert training.apply("check internal am I we for me", fix) == "check Internal MIB for me"


def test_a_lone_common_word_is_only_corrected_where_it_was_misheard():
    fix = training.corrections("Hey Jarvis, minimise it to the Dock.", "hey jarvis minimise it to the dog")
    assert fix == {"to the dog": "to the Dock"}
    assert training.apply("walk the dog", fix) == "walk the dog"
    assert training.apply("send it to the dog please", fix) == "send it to the Dock please"
    fix = training.corrections("Hey Jarvis, close the window.", "Hey Jarvis, clothes the window.")
    assert fix == {"clothes the window": "close the window"}
    assert training.apply("I bought new clothes", fix) == "I bought new clothes"


def test_nothing_is_learned_from_a_good_reading_or_a_different_sentence():
    assert training.corrections("Hey Jarvis, scroll down a bit.", "Hey Jarvis, scroll down a bit.") == {}
    assert training.corrections("Hey Jarvis, make it full screen.", "hey jarvis make it full-screen") == {}
    assert training.corrections("Hey Jarvis, close the window.", "what's the weather like in Paris tomorrow") == {}


def test_spelling_differences_are_not_mishearings():
    assert training.corrections("Hey Jarvis, minimise it to the Dock.", "hey jarvis minimize it to the dock") == {}
    assert training.corrections("Hey Jarvis, what's new in Internal - MIB on WhatsApp?",
                                "hey jarvis what's new in internal mab on whatsapp") == {"in internal mab": "in Internal MIB"}

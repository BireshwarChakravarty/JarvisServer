"""Misheard command words are put right; nothing else is touched (log item 18)."""
from jarvis.voice.names import context_line, fix_commands


def test_command_words_misheard_in_the_log():
    assert fix_commands("clothes the login item notification") == "close the login item notification"
    assert fix_commands("Yoes it") == "close it"
    assert fix_commands("remise it to the dog") == "minimise it to the Dock"
    assert fix_commands("open net flicks") == "open Netflix"
    assert fix_commands("make it full scream") == "make it full screen"


def test_ordinary_sentences_are_left_alone():
    for t in ["I need new clothes for the trip", "walk the dog at six", "what's up", "remind me about the doctor",
              "close friends are coming over"]:
        assert fix_commands(t) == t, t


def test_names_line_for_the_brain_is_compact():
    line = context_line({"apps": ["NFM", "Safari"], "WhatsApp chats": ["Internal - MIB", "Priya Shah"]})
    assert line == "apps: NFM, Safari; WhatsApp chats: Internal - MIB, Priya Shah"
    assert len(context_line({"apps": ["X" * 50] * 100})) <= 901

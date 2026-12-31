"""Talking over him stops him, with or without echo cancellation; his own voice in the mic never does."""
from jarvis.core.orchestrator import talking_over

HIS = [0.05, 0.06, 0.055, 0.07, 0.05, 0.06, 0.065, 0.058]      # his voice as the mic hears it, lately


def test_his_own_voice_in_the_mic_doesnt_interrupt_him():
    for rms in (0.05, 0.07, 0.12):                               # even his louder syllables
        assert not talking_over(rms, True, HIS, 0.03, 3.0, echo_cancelled=False)


def test_you_talking_clearly_over_him_does():
    assert talking_over(0.25, True, HIS, 0.03, 3.0, echo_cancelled=False)
    assert talking_over(0.15, True, HIS, 0.03, 2.0, echo_cancelled=False)      # Voice ID knows you: a lower bar


def test_quiet_sounds_and_non_speech_never_do():
    assert not talking_over(0.4, False, HIS, 0.03, 3.0, echo_cancelled=False)  # a door, a clap
    assert not talking_over(0.01, True, [], 0.03, 2.5, echo_cancelled=True)    # below your floor


def test_before_his_level_is_known_only_echo_cancellation_makes_it_safe():
    assert not talking_over(0.3, True, [0.05, 0.06], 0.03, 3.0, echo_cancelled=False)
    assert talking_over(0.3, True, [0.05, 0.06], 0.03, 2.5, echo_cancelled=True)

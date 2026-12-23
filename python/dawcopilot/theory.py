"""Deterministic music theory: chords and progressions -> DAW-independent actions."""
from __future__ import annotations

from . import SCHEMA

NOTE_NAMES = {"C": 0, "C#": 1, "Db": 1, "D": 2, "D#": 3, "Eb": 3, "E": 4, "F": 5,
              "F#": 6, "Gb": 6, "G": 7, "G#": 8, "Ab": 8, "A": 9, "A#": 10, "Bb": 10, "B": 11}

QUALITIES = {
    "": (0, 4, 7), "m": (0, 3, 7), "dim": (0, 3, 6), "aug": (0, 4, 8),
    "7": (0, 4, 7, 10), "maj7": (0, 4, 7, 11), "m7": (0, 3, 7, 10),
    "m7b5": (0, 3, 6, 10), "sus2": (0, 2, 7), "sus4": (0, 5, 7), "9": (0, 4, 7, 10, 14),
}


def parse_chord(symbol: str) -> tuple[int, tuple[int, ...]]:
    """'Dm7' -> (2, (0, 3, 7, 10))."""
    root = symbol[:2] if symbol[:2] in NOTE_NAMES else symbol[:1]
    if root not in NOTE_NAMES:
        raise ValueError(f"unknown root in chord {symbol!r}")
    quality = symbol[len(root):]
    if quality not in QUALITIES:
        raise ValueError(f"unknown chord quality {quality!r} in {symbol!r}")
    return NOTE_NAMES[root], QUALITIES[quality]


def voice(symbol: str, octave: int = 4) -> list[int]:
    """Close voicing with the root in the given octave (C4 = MIDI 60)."""
    root, intervals = parse_chord(symbol)
    base = 12 * (octave + 1) + root
    return [base + i for i in intervals]


def progression_notes(chords: list[str], beats_per_chord: float = 4.0,
                      octave: int = 4, velocity: int = 90, bass: bool = True) -> list[dict]:
    notes = []
    for i, ch in enumerate(chords):
        start = i * beats_per_chord
        pitches = voice(ch, octave)
        if bass:
            pitches = [pitches[0] - 12] + pitches
        for p in pitches:
            notes.append({"pitch": p, "velocity": velocity, "start_qn": start,
                          "length_qn": beats_per_chord})
    return notes


def progression_actions(chords: list[str], track_name: str = "Copilot Chords",
                        start_qn: float = 0.0, beats_per_chord: float = 4.0,
                        octave: int = 4, instrument: str | None = "ReaSynth") -> dict:
    actions = [{"type": "create_track", "name": track_name}]
    if instrument:
        actions.append({"type": "add_fx", "track": track_name, "fx_name": instrument})
    actions.append({
        "type": "create_midi_clip", "track": track_name, "name": " ".join(chords),
        "start_qn": start_qn, "length_qn": beats_per_chord * len(chords),
        "notes": progression_notes(chords, beats_per_chord, octave),
    })
    return {"schema": SCHEMA, "actions": actions}

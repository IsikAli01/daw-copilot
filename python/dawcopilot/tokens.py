"""Turn a project_state.json (any DAW) into REMI-style tokens for ML training.

Each MIDI clip becomes: BOS, Tempo_x, then per note Bar_n / Pos_p / Pitch / Vel / Dur, EOS.
Positions are quantised to 16th notes (4 per quarter note).
"""
from __future__ import annotations

STEPS_PER_QN = 4
VEL_BINS = 8


def _q(x: float) -> int:
    return int(round(x * STEPS_PER_QN))


def clip_tokens(clip: dict, tempo_bpm: float, beats_per_bar: int = 4) -> list[str]:
    toks = ["BOS", f"Tempo_{int(round(tempo_bpm / 5) * 5)}"]
    steps_per_bar = beats_per_bar * STEPS_PER_QN
    notes = sorted(clip.get("notes", []), key=lambda n: (n["start_qn"], n["pitch"]))
    last_bar, last_pos = -1, -1
    for n in notes:
        if n.get("muted"):
            continue
        step = _q(n["start_qn"])  # relative to clip start
        bar, pos = divmod(step, steps_per_bar)
        if bar != last_bar:
            toks.append(f"Bar_{bar}")
            last_bar, last_pos = bar, -1
        if pos != last_pos:
            toks.append(f"Pos_{pos}")
            last_pos = pos
        toks += [f"Pitch_{n['pitch']}",
                 f"Vel_{min(VEL_BINS - 1, n.get('velocity', 96) * VEL_BINS // 128)}",
                 f"Dur_{max(1, _q(n['length_qn']))}"]
    toks.append("EOS")
    return toks


def project_tokens(state: dict) -> list[list[str]]:
    """One token sequence per MIDI clip in the project."""
    beats = (state.get("time_signature") or [4, 4])[0]
    return [clip_tokens(c, state.get("tempo_bpm", 120), beats)
            for t in state.get("tracks", []) for c in t.get("clips", [])
            if c.get("type") == "midi" and c.get("notes")]

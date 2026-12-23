"""Write actions.json that adds a chord progression track to the DAW.

Usage: python make_chords.py Dm7 G7 Cmaj7 Am7 --out ../reaper/actions.json
"""
import argparse
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from dawcopilot.theory import progression_actions  # noqa: E402

p = argparse.ArgumentParser()
p.add_argument("chords", nargs="+")
p.add_argument("--beats", type=float, default=4.0, help="beats per chord")
p.add_argument("--start", type=float, default=0.0, help="start position in quarter notes")
p.add_argument("--octave", type=int, default=4)
p.add_argument("--track", default="Copilot Chords")
p.add_argument("--out", default=str(Path(__file__).resolve().parent.parent / "reaper" / "actions.json"))
a = p.parse_args()

doc = progression_actions(a.chords, a.track, a.start, a.beats, a.octave)
Path(a.out).write_text(json.dumps(doc, indent=2))
print(f"wrote {len(doc['actions'])} actions to {a.out}")

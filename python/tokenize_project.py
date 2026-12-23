"""Print ML tokens for an exported project. Usage: python tokenize_project.py project_state.json"""
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from dawcopilot.tokens import project_tokens  # noqa: E402

state = json.loads(Path(sys.argv[1]).read_text())
for seq in project_tokens(state):
    print(" ".join(seq))

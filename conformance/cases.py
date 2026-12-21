"""Single registry of trusted declarations shared by host checks."""
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CASES = {
    "clear": "ir/fixtures/clear/machine",
    "probe": "ir/fixtures/probe/machine",
    "counter": "examples/counter/machine",
    "turn": "examples/turn/machine",
}

def source(case, extension):
    if extension == "fnl" and case in ("counter", "turn"):
        directory = "tutorial" if case == "counter" else "turn"
        return ROOT / "spec/machines" / directory / "machine.fnl"
    return ROOT / (CASES[case] + "." + extension)

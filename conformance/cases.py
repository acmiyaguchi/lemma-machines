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


def finite_paths(machine):
    """Locate the native source and bounds for a named finite model."""
    names = {"capped-counter": "counter", "turn-policy": "turn"}
    if machine not in names:
        raise ValueError(f"no finite domain for {machine}")
    native = source(names[machine], "fnl")
    return native, native.with_name("domain.fnl")

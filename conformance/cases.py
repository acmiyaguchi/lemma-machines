"""Single registry of trusted declarations shared by host checks."""
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CASES = {
    "clear": "ir/fixtures/clear/machine",
    "probe": "ir/fixtures/probe/machine",
    "counter": "examples/counter/machine",
    "turn": "examples/turn/machine",
    "requests": "examples/turn-requests/machine",
    "approval": "examples/approval/policy",
    "mailbox": "examples/mailbox/policy",
    "dispatch": "verification/fixtures/dispatch/machine",
    "queues": "verification/fixtures/queues/machine",
    "tickets": "verification/fixtures/check-only/machine",
    "board": "examples/problems/queens",
}

def source(case, extension):
    # The board's Hy declaration ships inside the standalone Python package.
    if case == "board" and extension == "hy":
        return ROOT / "hosts/python/lemma/queens.hy"
    return ROOT / (CASES[case] + "." + extension)


def finite_paths(machine):
    """Locate the native source and bounds for a named finite model."""
    names = {"capped-counter": "counter", "turn-policy": "turn", "turn-requests": "requests",
             "approval": "approval", "dispatch": "dispatch", "queues": "queues", "tickets": "tickets"}
    if machine not in names:
        raise ValueError(f"no finite domain for {machine}")
    native = source(names[machine], "fnl")
    return native, native.with_name("domain.fnl")

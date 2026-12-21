"""Run finite model checks on temporary TypeScript exports, separately from replay."""
import argparse
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory
import time

import cases
import conformance
from lemma import codec
from ts_conformance import OVERLAP, STEERING, source_edit
from ts_machine import HERE, capture


def tlc(work, *options):
    return subprocess.run(["tlc", "-workers", "1", "-deadlock", *options, "Machine"],
                          cwd=work, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                          timeout=300)


def holds(work, name, expected, *options):
    result = tlc(work, *options)
    found = re.search(r"(\d+) distinct states found, 0 states left on queue", result.stdout)
    codec.require(result.returncode == 0 and "No error has been found" in result.stdout
                  and found and int(found[1]) == expected and "Finished in" in result.stdout, result.stdout)
    print(f"TLC {name}: {found[1]} distinct states, no violations")


def check(work, case):
    source = cases.source(case, "ts")
    path = work / f"{case}.ir"
    path.write_text(capture(source))
    machine = codec.read("ir", path.read_text())
    control = work / "control"
    control.mkdir()
    mutant = control / "mutant.ir"
    mutant.write_text(source_edit(work, source, OVERLAP if case == "counter" else STEERING))
    wrong = codec.read("ir", mutant.read_text())
    codec.require(codec.strip_locations(wrong) != codec.strip_locations(machine), "source edit lost")
    conformance.bridge("models", path, work)
    conformance.bridge("models", mutant, control)
    # No source locations are embedded in TLA+. A steering check can pass
    # vacuously if the bridge substitutes the original policy for the mutant.
    codec.require((work / "Machine.tla").read_bytes() != (control / "Machine.tla").read_bytes(),
                  "model did not reflect the TypeScript source edit")
    if case == "counter":
        print("TypeScript IR → TLC: limits 1..3, count 0..3, add 0..4, reset, stop absent/manual")
        holds(work, "reachability", 21)
        holds(work, "induction", 33, "-config", "Induction.cfg")
        # A model accidentally generated from the unchanged tutorial would pass.
        result = tlc(control)
        codec.require(result.returncode != 0 and "Invariant Deterministic is violated" in result.stdout
                      and "Finished in" in result.stdout, result.stdout)
        print("TLC caught the overlapping TypeScript guard (Deterministic)")
    else:
        start = time.monotonic()
        subprocess.run([conformance.FENNEL, "verification/correspondence/check.fnl", work, cases.source(case, "fnl").parent, path],
                       cwd=conformance.ROOT, check=True)
        print(f"Turn model correspondence took {time.monotonic() - start:.1f}s")
        # This policy defect passes the invariants. Only independent
        # expectations can distinguish it from the intended behavior.
        holds(control, "retained refusals mutant", 53)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("case", choices=["counter", "turn"])
    args = parser.parse_args()
    with TemporaryDirectory() as tmp:
        check(Path(tmp), args.case)


if __name__ == "__main__":
    main()

"""Four-way replay from actual external exports. Use 'make portable' at the root."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time

import cases
import elaboration
import observations
from lemma import codec
from lemma.frontend import parse
from lemma.runtime import boards, compare, queens as build, replay

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
FENNEL = os.getenv("FENNEL", "fennel")
SOURCES = {case: cases.source(case, "fnl") for case in cases.CASES}


def bridge(*args):
    if args[0] in ("relation", "counter-relation", "models"):
        machine = codec.read("ir", Path(args[1]).read_text())
        native, domain = cases.finite_paths(machine["name"])
        args = (*args, *(["-"] if len(args) == 2 else []), native, domain)
    return subprocess.check_output([FENNEL, "conformance/bridge.fnl", *args], cwd=ROOT, text=True)


def export(work, source, *options):
    return subprocess.run([FENNEL, ROOT / "scripts/machines/export.fnl", *options, source],
                          cwd=work, text=True, capture_output=True)


def pair(work, case, source, hy_machine):
    if case.startswith("queens"):
        text = source
    else:
        local = work / (case + ".fnl")
        shutil.copyfile(ROOT / source, local)
        a, b = export(work, local), export(work, local)
        for run in (a, b):
            codec.require(run.returncode == 0 and not run.stderr, run.stderr)
        codec.require(a.stdout == b.stdout, "unstable exporter")
        text = a.stdout
    fennel_machine = codec.read("ir", text)
    hy_text = codec.write("ir", hy_machine)
    hy_machine = codec.read("ir", hy_text)
    codec.require(codec.write("ir", codec.strip_locations(fennel_machine)) ==
                  codec.write("ir", codec.strip_locations(hy_machine)),
                  f"{case} canonical IR differs between frontends")
    for origin, raw, m in [("Fennel", text, fennel_machine), ("Hy", hy_text, hy_machine)]:
        path = work / f"{case}-{origin}.ir"
        path.write_text(raw)
        yield origin, path, m


def lemma_check(machine, checked, domain):
    return subprocess.run([FENNEL, "verification/machines/native.fnl", machine, domain, "--checked", checked],
                          cwd=ROOT, text=True, capture_output=True)


def check_block(work, exports, command=None):
    """Compare the checked machines of every host, then run each through the native checker.

    exports maps an origin to its shipped and checked text.
    """
    native, others = exports.pop("Fennel"), exports
    trees = {origin: [codec.write("ir", codec.strip_locations(codec.read("ir", text))) for text in pair]
             for origin, pair in [("Fennel", native), *others.items()]}
    codec.require(trees["Fennel"][0] != trees["Fennel"][1], "the block added nothing")
    domain = ROOT / Path(cases.source("tickets", "fnl")).with_name("domain.fnl")
    machines = []
    for origin, pair in [("Fennel", native), *others.items()]:
        codec.require(trees[origin] == trees["Fennel"], f"{origin} checking block differs from Fennel")
        paths = [work / f"tickets-{origin}{suffix}.ir" for suffix in ("", "-checked")]
        for path, text in zip(paths, pair):
            path.write_text(text)
        machines.append((origin, paths[1], codec.read("ir", pair[1])))
        result = lemma_check(*paths, domain)
        codec.require(result.returncode == 0 and "PASS tickets: 9 reachable states, 3 invariants" in result.stdout,
                      f"{origin}: {result.stdout}{result.stderr}")
        # A stale pair must not pass: the change would look like an assumption.
        late = work / "late.ir"
        changed = codec.read("ir", pair[0])
        changed["actions"][0]["guard"]["op"] = "<="
        late.write_text(codec.write("ir", changed))
        result = lemma_check(late, paths[1], domain)
        codec.require(result.returncode == 1 and "since action take differs" in result.stderr,
                      f"{origin} accepted a stale pair: {result.stdout}{result.stderr}")
        print(f"tickets {origin}: the native checker explores its block and rejects a stale pair")
    check_trace(work, "tickets-checked", machines, observations.tickets_checked(), command)


def check_trace(work, case, machines, expected, command=None):
    command = command or f"make portable CASE={case.split('-')[0]}"
    trace_path = work / f"{case}.trace"
    for origin, path, m in machines:
        text = codec.write("trace", expected, m)
        trace_path.write_text(text)
        trace = codec.read("trace", text, m)
        for backend in ("Python", "Lua"):
            label = f"{case} {origin} → {backend}"
            actual = (replay(m, trace) if backend == "Python" else
                      codec.read("trace", bridge("replay", path, trace_path), m))
            compare(expected, actual, label, command)
            print(f"{label}: {len(trace['events'])} observations match")


# States and queries of the cases with outputs, arrays or queues, from the native
# search and the number of inputs each domain file allows.
FINITE = {"requests": (6, 53, 43), "approval": (1, 126, 20), "dispatch": (1, 9, 7), "queues": (1, 236, 11)}


def exhaust(work, case, path, m, others=()):
    """Replay every reachable call that the compiled Fennel module answered."""
    roots, states, inputs = FINITE[case]
    trace = codec.read("trace", bridge("relation", path), m)
    asked = {codec.encode(e["pre"]) for e in trace["events"] if "pre" in e}
    queries = [e for e in trace["events"] if "pre" in e]
    found = {codec.encode(e["post"]) for e in trace["events"] if "init" in e and "post" in e}
    codec.require((len(found), len(asked), len(queries)) == (roots, states, states * inputs),
                  f"unexpected {case} domain: {len(found)}, {len(asked)}, {len(queries)}")
    for name, run in [("Python", replay), *others]:
        compare(trace, run(m, trace), f"{case} {name}", f"make portable CASE={case}")
        print(f"{case} {name}: {len(queries)} reachable calls match compiled Fennel")
    return trace


def block_exports(work, source):
    runs = [export(work, source, *options) for options in ([], ["--checked"])]
    for run in runs:
        codec.require(run.returncode == 0, run.stderr)
    return [run.stdout for run in runs]


def isolated(work):
    # No repository imports, executable search path, Fennel, Lua or solver.
    isolated_dir = work / "standalone"
    shutil.copytree(ROOT / "hosts/python/lemma", isolated_dir / "lemma", ignore=shutil.ignore_patterns("__pycache__"))
    for case in ("counter", "turn"):
        command = [sys.executable, "-m", "lemma", "replay", f"{case}-Fennel.ir", f"{case}.trace"]
        for artifact in command[-2:]:
            shutil.copyfile(work / artifact, isolated_dir / artifact)
        result = subprocess.check_output(command, env={"PATH": ""}, cwd=isolated_dir, text=True)
        codec.require(result == (work / f"{case}.trace").read_text(), "isolated replay differs")
    print("standalone Python consumer passed")


def queens(work, reference):
    for n in (4, 8):
        expected = None
        for origin, path, m in pair(work, f"queens{n}", bridge("queens", str(n)), build(n)):
            for backend in ("Lua", "Python"):
                start = time.perf_counter()
                if backend == "Lua":
                    count, *solutions = bridge("boards", path, str(n)).split()
                    count = int(count)
                else:
                    count, solutions = boards(m, n)
                if expected is None:
                    expected = count, solutions
                codec.require(expected == (count, solutions), f"{origin} → {backend} differs at N={n}")
                if reference and n == 4:
                    codec.require(set(reference.read_text().split()) == set(solutions),
                                  "TLC board mismatch")
                print(f"N={n} {origin} → {backend}: {count} prefixes, {len(solutions)} boards "
                      f"in {time.perf_counter()-start:.3f}s")
    bad = pair(work, "queens-bad", bridge("queens", "4", "bad"), build(4, True))
    check_trace(work, "queens-bad", bad, observations.diagonal())


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("case", nargs="?", choices=[*SOURCES, "queens"])
    parser.add_argument("--reference", type=Path)
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        invalid = work / "invalid.fnl"
        invalid.write_text("(defmachine invalid (state {:n int}) (init [] {:n 1}))")
        result = export(work, invalid)
        codec.require(result.returncode and result.stderr and not result.stdout, "partial export")
        for case, path in SOURCES.items():
            if not args.case or args.case == case:
                src = cases.source(case, "hy")
                machines = list(pair(work, case, path, parse(src.read_text(), str(src))))
                if case == "clear":
                    elaboration.check_clear(machines)
                if case == "probe":
                    elaboration.check_joins(machines)
                elaboration.rejections(work, case, export, ROOT / path, src)
                check_trace(work, case, machines, getattr(observations, case)())
                if case in FINITE:
                    exhaust(work, case, *machines[1][1:])
                if case == "tickets":
                    check_block(work, {"Fennel": block_exports(work, ROOT / path),
                                       "Hy": [codec.write("ir", parse(src.read_text(), str(src), checked))
                                              for checked in (False, True)]})
        if not args.case:
            isolated(work)
        if not args.case or args.case == "queens":
            queens(work, args.reference)


if __name__ == "__main__":
    main()

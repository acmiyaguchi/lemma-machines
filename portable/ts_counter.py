"""Capture a typed counter, emit a standalone JS module and check its observations."""
import argparse
import json
from pathlib import Path
import re
import subprocess
import sys
from tempfile import TemporaryDirectory

import conformance
import observations
from lemma import codec, schema
from lemma.frontend import parse
from lemma.runtime import compare

HERE = Path(__file__).resolve().parent
TS = HERE / "typescript"
COUNTER = HERE / "machines/counter.ts"
COMMAND = "nix develop .#typescript -c make typescript"


def capture(source):
    result = subprocess.run(["node", TS / "capture.cjs", source], text=True, capture_output=True)
    if result.returncode:
        codec.require(not result.stdout, "partial TypeScript export")
        raise ValueError(result.stderr.strip())
    tree = schema.normalize(json.loads(result.stdout))
    return codec.write("ir", tree)


def emit(machine):
    # Embed data as a quoted JSON document, never as a JS expression from the source.
    # Use the original integer token even when conversion to Number loses precision.
    data = json.dumps(json.dumps(codec.strip_locations(machine), separators=(",", ":")))
    return (TS / "runtime.cjs").read_text() + (
        f'\nmodule.exports = compile(JSON.parse({data}, (_, v, context) =>\n'
        '  typeof v === "number" ? BigInt(context.source) : v));\n'
    )


def replay(module, trace):
    queries = [{k: e[k] for k in ("pre", "input", "args", "init") if k in e} for e in trace["events"]]
    output = subprocess.check_output(["node", TS / "replay.cjs", module],
                                     input=json.dumps(queries), text=True)
    return dict(machine=trace["machine"], events=json.loads(output))


def edit(text, old, new):
    codec.require(text.count(old) == 1, f"expected exactly one {old!r}")
    return text.replace(old, new)


def controls(work, machine, expected):
    source = COUNTER.read_text()
    mutant = work / "mutant.ts"
    for expr, reason in [
        ("state.count += input.by", "unsupported operator +="),
        ("state.count++", "unsupported expression"),
        ("state.count + outside", "external capture outside"),
        ("BigInt(input.by)", "unsupported call BigInt"),
        ("input.why", "Property 'why' does not exist"),
        ("9223372036854775808n", "integer literal outside"),
    ]:
        mutant.write_text(edit(source, "state.count + input.by", expr))
        try:
            capture(mutant)
        except ValueError as exc:
            codec.require(re.search(r"mutant\.ts:\d+:\d+: ", str(exc)) and reason in str(exc), str(exc))
        else:
            raise AssertionError(f"accepted {expr}")

    mutant.write_text(edit(source, "input.by < room", "input.by <= room"))
    wrong_path = work / "overlap.ir"
    wrong_path.write_text(capture(mutant))
    wrong = codec.read("ir", wrong_path.read_text())
    codec.require(codec.strip_locations(wrong) != codec.strip_locations(machine), "guard edit lost")
    unsafe = edit(emit(machine), "checked(a(env) - b(env))", "BigInt.asIntN(64, a(env) - b(env))")
    module = work / "mutant.cjs"
    for label, code, pre, action in [
        ("overlapping guard", emit(wrong), [1, 3, "counting", []], "add-below"),
        ("wrapping arithmetic", unsafe, [codec.MIN, 1, "counting", []], "add-to-limit"),
    ]:
        module.write_text(code)
        actual = replay(module, expected)
        index = next(i for i, e in enumerate(expected["events"]) if e.get("pre") == pre)
        codec.require(actual["events"][index].get("action") == action, f"unexpected {label} witness")
        try:
            compare(expected, actual, label, COMMAND)
        except AssertionError as exc:
            codec.require(f"{label} event {index+1}\n" in str(exc), str(exc))
            print(f"JavaScript control caught {label} at event {index+1}")
        else:
            raise AssertionError(f"surviving {label} mutant")
    return wrong_path


def relation(work, path, machine, module):
    trace = codec.read("trace", conformance.bridge("counter-relation", path), machine)
    roots = [e for e in trace["events"] if "init" in e]
    queries = [e for e in trace["events"] if "pre" in e]
    disabled = sum(e.get("failure") == "disabled" for e in queries)
    codec.require(sorted(e["init"] for e in roots) == [[1], [2], [3]], "wrong counter parameters")
    inputs = [("add", [n]) for n in range(5)] + [("stop", [[]]), ("stop", [["manual"]]), ("reset", [])]
    states = {codec.encode(e["pre"]) for e in queries}
    actual = {(codec.encode(e["pre"]), e["input"], codec.encode(e["args"])) for e in queries}
    expected = {(s, tag, codec.encode(args)) for s in states for tag, args in inputs}
    codec.require(len(states) == 21 and actual == expected and len(queries) == 168 and disabled == 117,
                  "unexpected counter coverage")
    conformance.check_trace(work, "counter-relation", [("TypeScript", path, machine)], trace, COMMAND)
    compare(trace, replay(module, trace), "JavaScript reachable relation", COMMAND)
    print("JavaScript matches native exploration at 3 roots and 168 queries (117 disabled)")


def tlc(work, *options):
    return subprocess.run(["tlc", "-workers", "1", "-deadlock", *options, "Machine"],
                          cwd=work, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)


def models(work, path, overlap):
    conformance.bridge("models", path, work)
    print("TypeScript IR → TLC: limits 1..3, count 0..3, add 0..4, reset, stop absent/manual")
    for name, options, expected in [("reachability", [], 21),
                                    ("induction", ["-config", "Induction.cfg"], 33)]:
        result = tlc(work, *options)
        found = re.search(r"(\d+) distinct states found", result.stdout)
        codec.require(result.returncode == 0 and "No error has been found" in result.stdout
                      and found and int(found[1]) == expected, result.stdout)
        print(f"TLC {name}: {expected} distinct states, no violations")
    # A model accidentally generated from the unchanged tutorial would pass.
    control = work / "overlap"
    control.mkdir()
    conformance.bridge("models", overlap, control)
    result = tlc(control)
    codec.require(result.returncode != 0 and "Invariant Deterministic is violated" in result.stdout,
                  result.stdout)
    print("TLC caught the overlapping TypeScript guard (Deterministic)")


def check(work, text, machine):
    path = work / "counter-TypeScript.ir"
    path.write_text(text)
    hy = COUNTER.with_suffix(".hy")
    originals = list(conformance.pair(work, "counter", "spec/machines/tutorial/machine.fnl",
                                      parse(hy.read_text(), str(hy))))
    for origin, _, original in originals:
        codec.require(codec.write("ir", codec.strip_locations(machine)) ==
                      codec.write("ir", codec.strip_locations(original)), f"IR differs from {origin}")
    print("Fennel, Hy and TypeScript canonical IR agree after stripping locations")
    expected = observations.counter()
    conformance.check_trace(work, "counter", [*originals, ("TypeScript", path, machine)], expected, COMMAND)
    module = work / "counter.cjs"
    module.write_text(emit(machine))
    subprocess.run(["node", TS / "test.cjs", module], check=True)
    compare(expected, replay(module, expected), "JavaScript", COMMAND)
    print(f"TypeScript → JavaScript: {len(expected['events'])} handwritten observations match")
    overlap = controls(work, machine, expected)
    relation(work, path, machine, module)
    models(work, path, overlap)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("check", help="check the repository's capped counter")
    for name, help_text in [("export", "write canonical v1 IR"), ("emit", "write a CommonJS module")]:
        command = commands.add_parser(name, help=help_text)
        command.add_argument("source", type=Path, nargs="?", default=COUNTER,
                             help="trusted TypeScript counter declaration")
    args = parser.parse_args()
    try:
        text = capture(COUNTER if args.command == "check" else args.source)
        machine = codec.read("ir", text)
    except ValueError as exc:
        parser.error(str(exc))
    if args.command == "export":
        sys.stdout.write(text)
    elif args.command == "emit":
        sys.stdout.write(emit(machine))
    else:
        with TemporaryDirectory() as tmp:
            check(Path(tmp), text, machine)


if __name__ == "__main__":
    main()

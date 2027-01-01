"""Solver-free TypeScript checks over the shared cases and finite relations."""
import argparse
from copy import deepcopy
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory

import cases
import comparison
import conformance
import elaboration
import observations
from lemma import codec
from lemma.frontend import parse
import ts_coverage
from ts_machine import HERE, TS, build, capture, emit
import ts_replay

COMMAND = "nix develop .#typescript -c make typescript-check"
OVERLAP = ("input.by < room", "input.by <= room")
STEERING = ("return steered$q ? 0n : refusals;", "return refusals;")


def edit(text, old, new):
    codec.require(text.count(old) == 1, f"expected exactly one {old!r}")
    return text.replace(old, new)


def source_edit(work, source, change):
    mutant = work / "mutant.ts"
    mutant.write_text(edit(source.read_text(), *change))
    return capture(mutant)


def reject(work, source, old, new, reason):
    try:
        source_edit(work, source, (old, new))
    except ValueError as exc:
        codec.require(re.search(r"mutant\.ts:\d+:\d+: ", str(exc)) and reason in str(exc), str(exc))
    else:
        raise AssertionError(f"accepted {new}")


def caught(work, machine, trace, code, label, field, event, witness=None):
    module = work / "mutant.cjs"
    module.write_text(code)
    actual = ts_replay.replay(module, machine, trace)
    try:
        comparison.check(machine, trace, actual, label, COMMAND)
    except AssertionError as exc:
        lines = str(exc).splitlines()
        codec.require(lines[0] == f"{label} event {event}: first difference at {field}", str(exc))
        if witness:
            prefix, query = witness
            codec.require(lines[1] == f"prefix {prefix}, query {query}", str(exc))
        print("JavaScript control caught", *lines[:2], sep="\n  ")
        return actual
    raise AssertionError(f"surviving {label} mutant")


def controls(work, case, source, machine, expected):
    code = emit(machine)
    if case == "clear":
        wrong = deepcopy(machine)
        wrong["actions"].reverse()
        actual = caught(work, machine, expected, emit(wrong), "reversed actions", "enabled", 2)
        event = actual["events"][1]
        codec.require(event["post"] == expected["events"][1]["post"] and event["action"] == "fallback",
                      "priority control must preserve the successor")
        module = work / "mutation.cjs"
        for target in ("state.count", "input.type"):
            hook = "function enabled(state, input) {"
            module.write_text(edit(code, hook, hook + f" {target} = 0n;"))
            try:
                ts_replay.replay(module, machine, expected)
            except ValueError as exc:
                codec.require("TypeError: Cannot assign to read only property" in str(exc), str(exc))
            else:
                raise AssertionError(f"accepted caller mutation of {target}")
    elif case == "counter":
        for expr, reason in [
            ("state.count += input.by", "unsupported operator +="),
            ("state.count++", "unsupported expression"),
            ("state.count + outside", "external capture outside"),
            ("BigInt(input.by)", "unsupported call BigInt"),
            ("input.why", "Property 'why' does not exist"),
            ("9223372036854775808n", "integer literal outside"),
        ]:
            reject(work, source, "state.count + input.by", expr, reason)
        wrong = codec.read("ir", source_edit(work, source, OVERLAP))
        codec.require(codec.strip_locations(wrong) != codec.strip_locations(machine), "guard edit lost")
        actual = caught(work, machine, expected, emit(wrong), "overlapping guard", "enabled", 6)
        codec.require(actual["events"][5]["action"] == "add-below", "wrong exact-fill witness")
        unsafe = edit(code, "checked(a(env) - b(env))", "BigInt.asIntN(64, a(env) - b(env))")
        actual = caught(work, machine, expected, unsafe, "wrapping arithmetic", "enabled", 16)
        codec.require(actual["events"][15]["action"] == "add-to-limit", "wrong overflow witness")
    elif case == "probe":
        reject(work, source, "input.keep ? false : undefined", "input.keep ? false : 1n", "not assignable")
        reject(work, source, "defaultValue(input.v, state.a + 1n)", "input.v ?? (state.a + 1n)",
               "unsupported operator ??")
        lazy = edit(code, "const fallback = b(env);",
                    "const fallback = value === undefined ? b(env) : undefined;")
        caught(work, machine, expected, lazy, "lazy default", "action", 11)
        sequential = edit(code, "assign ? assign(env)",
                          "assign ? assign({ ...env, state: { ...env.state, ...Object.fromEntries(result) } })")
        caught(work, machine, expected, sequential, "sequential swap", "post.b", 2)
    elif case == "turn":
        reject(work, source, '"cap?"?: boolean;', '"disabled?"?: boolean;', "duplicate or reserved field")
        reject(work, source, 'name: "reply-error"', 'name: "tools?"', "duplicate or empty declaration tools?")
        reject(work, source, 'name: "reply-poll"', 'name: "reply-error"', "duplicate or empty declaration")
        reject(work, source, "tool$hchoice?: string", "limit?: string", "duplicate parameter limit")
        reject(work, source, "defaultValue(input.error, \"unknown\")", 'input["injected?"]', "injected?")
        reject(work, source, "function tools$q", "function tools$z", "unknown name escape")
        reject(work, source, "return calls$q &&", "let live = calls$q; return live &&", "const")
        wrong = codec.read("ir", source_edit(work, source, STEERING))
        caught(work, machine, expected, emit(wrong), "retained refusals", "post.refusals", 2)
        return wrong
    elif case == "approval":
        for old, new, reason in [
            ('at(state.allowed, input.tool)', 'at(state.allowed, "walk")', "not assignable"),
            ("push(state.waiting, call)", "push(state.waiting, { id: 1n })", "missing in type"),
            ("push(state.waiting, call)", "[call]", "use push or each"),
            ("c => c.id === input.id", "c => c === input.id", "no overlap"),
            ('type: "ask", call', 'type: "shout", call', "not assignable"),
            ("credit: state.credit - 1n", "credit: state.credit / 2n", "unsupported operator /"),
            ("find(state.waiting, c => c.id === input.id)", "state.waiting.length", "not assignable"),
            ("const burst = 2n;", "const burst = 2n; let extra = 1n;", "expected one machine constant"),
            ('name: "late"', 'name: "deny"', "duplicate or empty declaration deny"),
            ("state.credit + 2n * input.ticks", "state.credit * input.ticks", "* needs a constant int operand"),
        ]:
            reject(work, source, old, new, reason)
        # The outputs alone tell a call that ran from one that was refused.
        silent = edit(code, "return a.emit ? [...result, outputs(a.emit, env)] : result;",
                      "return a.emit ? [...result, outputs(a.emit, env).slice(1)] : result;")
        caught(work, machine, expected, silent, "lost output", "outputs", 2)
        early = edit(code, "queue.toSpliced(Number(i) - 1, 1)", "queue.toSpliced(0, 1)")
        caught(work, machine, expected, early, "wrong item removed", "post.waiting", 6)
    elif case == "tickets":
        for old, new, reason in [
            ("guard: state => state.open < state.cap", "guard: state => !state.closed", "does not exist"),
            ("state.open < state.cap", "state.open < n", "unknown name n"),
            ("open: state.open + 1n", "closed: true", "no properties in common"),
            ("held: put(state.held, input.id, true)", "open: 1n", "no properties in common"),
            ("(cap: bigint) => ({ requires: [cap <= n]", "(top: bigint) => ({ requires: [top <= n]", "the parameters of the machine"),
            ('{ name: "close", input: "close", guard', '{ name: "close", input: "take", guard', "not assignable"),
            ("Checking<State, Input, CheckState, CheckInput>", "Checking<State, Input>", "expected Checking<"),
            ('"closed-empty"', '"take"', "duplicate or empty declaration take"),
        ]:
            reject(work, source, old, new, reason)
        late = edit(code, "a(env) < b(env)", "a(env) <= b(env)")
        caught(work, machine, expected, late, "ticket past the cap", "enabled", 5)
    elif case == "dispatch":
        always = edit(code, "emit.filter(x => !x.when || x.when(env))", "emit")
        caught(work, machine, expected, always, "ignored condition", "outputs", 7)
    elif case == "queues":
        outer = edit(code, "const [queue, ...captured] = args.map(f => f(env));",
                     "const [queue, ...captured] = args.map(f => f(env)).reverse();")
        try:
            caught(work, machine, expected, outer, "mixed captures", "action", 4)
        except ValueError as exc:
            codec.require("TypeError" in str(exc), str(exc))


def turn_controls(work, path, machine, trace, wrong):
    module = work / "steering.cjs"
    build(wrong, module)
    actual = ts_replay.replay(module, wrong, trace)
    ts_coverage.steering(work, path, machine, actual, mutant=True)
    # Lose the increment on the second refusal in JavaScript only. A root
    # query cannot expose this defect, so the prefix must include a settlement.
    bad = edit(emit(machine), "checked(a(env) + b(env))",
               "a(env) === 1n ? a(env) : checked(a(env) + b(env))")
    reply = dict(input="reply", args=[True, [], False, "length"])
    prefix = [dict(init=[2, ["none"]]), reply, dict(input="settled", args=[])]
    caught(work, machine, trace, bad, "lost second refusal", "post.refusals", 1625, (prefix, reply))


def check(work, case):
    source = cases.source(case, "ts")
    path = work / f"{case}-TypeScript.ir"
    path.write_text(capture(source))
    machine = codec.read("ir", path.read_text())
    hy = cases.source(case, "hy")
    originals = list(conformance.pair(work, case, conformance.SOURCES[case], parse(hy.read_text(), str(hy))))
    for origin, _, original in originals:
        codec.require(codec.write("ir", codec.strip_locations(machine)) ==
                      codec.write("ir", codec.strip_locations(original)), f"{case} IR differs from {origin}")
    print(f"{case}: Fennel, Hy and TypeScript canonical IR agree after stripping locations")
    machines = [*originals, ("TypeScript", path, machine)]
    if case == "clear":
        elaboration.check_clear(machines)
    if case == "probe":
        elaboration.check_joins(machines)
    expected = getattr(observations, case)()
    conformance.check_trace(work, case, machines, expected, COMMAND)
    module = work / f"{case}.cjs"
    build(machine, module)
    if case == "counter":
        subprocess.run(["node", TS / "test.cjs", module], check=True)
    actual = ts_replay.replay(module, machine, expected)
    comparison.check(machine, expected, actual, case, COMMAND)
    print(f"{case} TypeScript → JavaScript: {len(expected['events'])} handwritten observations match")
    wrong = controls(work, case, source, machine, expected)
    if case in conformance.FINITE:
        conformance.exhaust(work, case, path, machine,
                            [("JavaScript", lambda m, trace: ts_replay.replay(module, m, trace))])
    if case == "tickets":
        conformance.check_block(work, {"Fennel": conformance.block_exports(work, conformance.ROOT / conformance.SOURCES[case]),
                                       "TypeScript": [capture(source), capture(source, True)]}, COMMAND)
    if case in ("counter", "turn"):
        trace = ts_coverage.relation(work, case, path, machine, module, COMMAND)
        if case == "turn":
            turn_controls(work, path, machine, trace, wrong)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("case", nargs="?", choices=list(conformance.SOURCES))
    args = parser.parse_args()
    ts_coverage.operations()
    for case in ([args.case] if args.case else conformance.SOURCES):
        with TemporaryDirectory() as tmp:
            check(Path(tmp), case)


if __name__ == "__main__":
    main()

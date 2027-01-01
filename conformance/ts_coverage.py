"""Independent test domains for exhaustive replay. Never derive them from the export."""
from itertools import product

import cases
import comparison
import conformance
from lemma import codec
from lemma.runtime import replay as python_replay
from ts_machine import surface
import ts_replay


def domain(case):
    limits = (1, 2, 3)
    if case == "counter":
        params = [[limit] for limit in limits]
        inputs = [("add", [n]) for n in range(5)] + [("stop", [[]]), ("stop", [["manual"]]), ("reset", [])]
        return params, inputs, (3, 21, 168, 117, 51)
    if case == "turn":
        flags = (False, True)
        params = [[n, choice] for n, choice in product(limits, ([], ["none"], ["auto"]))]
        stops = ("stop", "length", "tool-use", "aborted", "error")
        replies = product(flags, ([], ["probe"]), flags, stops)
        inputs = [("polled", [v]) for v in flags] + [("reply", list(row)) for row in replies] + [("settled", [])]
        return params, inputs, (6, 53, 2279, 1935, 344)
    raise ValueError(f"no exhaustive domain for {case}")


def coverage(case, trace):
    params, inputs, counts = domain(case)
    initial = [e for e in trace["events"] if "init" in e]
    codec.require(trace["events"][:len(params)] == initial, f"{case} must enumerate all roots first")
    codec.require(sorted(codec.encode(e["init"]) for e in initial) == sorted(map(codec.encode, params)),
                  f"wrong {case} parameter tuples")
    roots = {codec.encode(e["post"]) for e in initial}
    reached = set(roots)
    queries = set()
    disabled = accepted = 0
    for e in trace["events"]:
        if "init" in e:
            continue
        state = codec.encode(e["pre"])
        codec.require(state in reached, f"unreachable query {e}")
        key = (state, e["input"], codec.encode(e["args"]))
        codec.require(key not in queries, f"duplicate query {key}")
        queries.add(key)
        if e.get("failure") == "disabled":
            codec.require(e.get("enabled") == [], f"enabled disabled input {e}")
            disabled += 1
        else:
            codec.require("post" in e and e.get("enabled") == [e.get("action")], f"invalid decision {e}")
            accepted += 1
            reached.add(codec.encode(e["post"]))
    expected = {(s, tag, codec.encode(args)) for s in reached for tag, args in inputs}
    codec.require(queries == expected, f"wrong {case} input set or incomplete coverage")
    actual = len(roots), len(reached), len(queries), disabled, accepted
    codec.require(actual == counts, f"unexpected {case} domain {actual}, expected {counts}")
    print(f"{case}: {len(initial)} tuples, {len(roots)} roots, {len(reached)} states, "
          f"{len(queries)} queries ({disabled} disabled, {accepted} accepted)")


def check_coverage_controls(trace):
    # Keep every aggregate count intact while losing an initialization or
    # a disabled query. Each pair has equal outcomes at the first root.
    events = trace["events"]
    for source, target, reason in [(0, 2, "parameter tuples"), (9, 10, "duplicate query")]:
        a, b = events[source], events[target]
        codec.require(a != b and a.get("post") == b.get("post") and a.get("failure") == b.get("failure"),
                      "coverage control needs distinct choices with identical outcomes")
        changed = events.copy()
        changed[target] = a
        try:
            coverage("turn", dict(trace, events=changed))
        except ValueError as exc:
            codec.require(reason in str(exc), str(exc))
        else:
            raise AssertionError("coverage accepted a repeated choice")
    print("turn coverage controls caught a repeated parameter tuple and a repeated disabled input")


def steering(work, path, m, trace, mutant=False):
    # The existing independent rule sees only observed transitions.
    observed = work / "observed.trace"
    observed.write_text(codec.write("trace", trace, m))
    summary, *violations = conformance.bridge("steering", path, observed).splitlines()
    applicable, witnesses, failures = map(int, summary.split())
    codec.require((applicable, witnesses) == (80, 20), f"unexpected steering coverage {summary}")
    want = ["post.refusals = 1, expected 0"] * witnesses if mutant else []
    codec.require(violations == want and failures == len(want), f"steering: {summary}, {violations[:1]}")
    print(f"steering {'mutant' if mutant else 'baseline'}: {applicable} applicable, "
          f"{witnesses} witnesses, {failures} violations")


def relation(work, case, path, machine, module, command):
    # The bridge validates the TypeScript export against native compiled Fennel
    # before publishing the interpreter's complete, ordered observations.
    raw = conformance.bridge("relation", path)
    trace = codec.read("trace", raw, machine)
    coverage(case, trace)
    queries = work / f"{case}-relation.trace"
    queries.write_text(raw)
    lua = codec.read("trace", conformance.bridge("replay", path, queries), machine)
    python = python_replay(machine, trace)
    js = ts_replay.replay(module, machine, trace)
    for name, actual in [("portable Lua", lua), ("Python", python), ("JavaScript", js)]:
        comparison.check(machine, trace, actual, f"{case} {name}", command)
        print(f"{case} {name}: {len(trace['events'])} native observations match")
    if case == "turn":
        check_coverage_controls(trace)
        steering(work, path, machine, js)
    return trace


# Every form a TypeScript declaration can produce. The paired cases must use all
# of them, so none is supported on paper only.
OPERATIONS = set("""* + - < <= = > >= and at choose const count default defn emit enum find first for if
    init input invariant length let max min not not= on option or output push put queue remove requires
    some? state action array when assume checking track""".split())


def operations():
    used, helpers = set(), set()

    def visit(form):
        if form["k"] == "call":
            used.add(form["items"][0]["parts"][0])
            if form["items"][0]["parts"] == ["defn"]:
                helpers.add(form["items"][1]["parts"][0])
        for x in form.get("items", []):
            visit(x)
        for _, x in form.get("entries", []):
            visit(x)
    for case in cases.CASES:
        for statement in surface(cases.source(case, "ts"))["statements"]:
            visit(statement)
    codec.require(not OPERATIONS - used, f"no TypeScript case uses {sorted(OPERATIONS - used)}")
    codec.require(not used - OPERATIONS - helpers, f"unlisted forms {sorted(used - OPERATIONS - helpers)}")
    print(f"the TypeScript cases use all {len(OPERATIONS)} forms")

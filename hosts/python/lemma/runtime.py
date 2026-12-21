"""Replay independent observations, recording the first divergent event."""
from copy import deepcopy
from pathlib import Path

from .backend import Failure, Machine
from .codec import encode, require
from .frontend import parse
from .schema import pack, unpack


def arguments(fields, values):
    try:
        return unpack(fields, values)
    except ValueError as exc:
        raise Failure("malformed") from exc


def observe(machine, event):
    m = machine.ir
    out = {k: event[k] for k in ("init", "pre", "input", "args") if k in event}
    try:
        if "init" in event:
            row = arguments(m["params"], event["init"])
            args = [row.get(p["name"]) for p in m["params"]]
            before = deepcopy(args)
            try:
                result = machine.initial(*args)
            finally:
                require(args == before, "initializer mutated caller data")
        else:
            state = arguments(m["state"], event["pre"])
            tag = event["input"]
            if tag not in machine.inputs:
                raise Failure("malformed")
            data = dict(arguments(machine.inputs[tag], event["args"]), type=tag)
            before = deepcopy([state, data])
            try:
                try:
                    out["enabled"] = machine.enabled(state, data)
                except Failure as exc:
                    if exc.kind != "evaluation":
                        raise
                result, out["action"], *emitted = machine.step_with_action(state, data)
                require(result is not state and result is not data, "aliased successor")
            finally:
                require(encode(before) == encode([state, data]), "step mutated caller data")
    except Failure as exc:
        out["failure"] = exc.kind
    else:
        out["post"] = pack(m["state"], result)
        for outputs in emitted if "init" not in event else ():
            out["outputs"] = [dict(kind=o["type"], args=pack(machine.outputs[o["type"]], o)) for o in outputs]
    return out


def replay(m, trace):
    machine = Machine(m)
    return dict(machine=m["name"], events=[observe(machine, e) for e in trace["events"]])


def compare(expected, actual, source, command):
    require(actual["machine"] == expected["machine"], "trace machine mismatch")
    for i in range(max(len(expected["events"]), len(actual["events"]))):
        a, b = (t["events"][i:i+1] for t in (expected, actual))
        if encode(a) != encode(b):
            raise AssertionError(f"{source} event {i+1}\nexpected {a}\nobserved {b}\nreplay with {command}")


def queens(n, mutant=False):
    """The declaration in queens.hy at another size, or without one diagonal."""
    path = Path(__file__).with_name("queens.hy")
    text = path.read_text().replace("(const n 4)", f"(const n {n})")
    if mutant:
        fault = " (not= taken (- c apart))"
        require(fault in text, "queens fault not found")
        text = text.replace(fault, "")
    return parse(text, str(path))


def boards(m, n):
    machine = Machine(m)
    stack = [machine.initial()]
    seen, results = set(), set()
    while stack:
        s = stack.pop()
        cols = tuple(s[f"q{i}"] for i in range(1, n+1))
        r = s["row"]
        key = (r, *cols)
        require(key not in seen and 0 <= r <= n, "duplicate or invalid prefix")
        seen.add(key)
        require(all(v == 0 for v in cols[r:]), "nonempty suffix")
        for i, v in enumerate(cols[:r]):
            require(1 <= v <= n and all(abs(v - cols[j]) not in (0, i-j) for j in range(i)),
                    "invalid placement")
        if r == n:
            results.add("".join(map(str, cols)))
        for c in range(1, n+1):
            data = {"type": f"col-{c}"}
            enabled = machine.enabled(s, data)
            if enabled:
                require(len(enabled) == 1 and r < n, "bad placement dispatch")
                stack.append(machine.step(s, data))
    require((len(seen), len(results)) == {4: (17, 2), 8: (2057, 92)}[n], "wrong board counts")
    if n == 4:
        require(results == {"2413", "3142"}, "wrong four-queen boards")
    return len(seen), sorted(results)

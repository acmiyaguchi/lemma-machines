"""Compile validated IR to Hy. Only generated identifiers enter source text."""
import hy
from .codec import MIN, MAX, validate
from .schema import accepts


class Failure(Exception):
    def __init__(self, kind, detail=""):
        self.kind = kind
        super().__init__(kind + (" " + str(detail) if detail else ""))


def fail(kind, detail=""):
    raise Failure(kind, detail)


def checked(x):
    if not MIN <= x <= MAX:
        fail("evaluation", "integer overflow")
    return x


def present(record):
    return {k: v for k, v in record.items() if v is not None}


def emit(m):
    validate("ir", m, None)
    constants, helpers, code = [], {}, ["(do"]

    def const(x):
        constants.append(x)
        return f"(get pool {len(constants)-1})"

    def expr(e, names):
        op = e["op"]
        if op == "lit":
            return const(e["value"])
        if op == "none":
            return "None"
        if op == "some":
            return expr(e["arg"], names)
        if op in ("state", "input"):
            return f"(.get {op} {const(e['field'])})"
        if op == "var":
            return names[e["name"]]
        args = [expr(x, names) for x in e["args"]]
        if op == "if":
            result = args.pop()
            while args:
                yes, test = args.pop(), args.pop()
                result = f"(if {test} {yes} {result})"
            return result
        if op == "some?":
            return f"(is-not {args[0]} None)"
        if op == "call":
            op = helpers[e["name"]]
        else:
            op = {"not=": "!=", "default": "fallback"}.get(op, op)
        call = f"({op} {' '.join(args)})"
        return f"(checked {call})" if op in ("+", "-") else call

    def params(ps):
        return {p["name"]: f"p{i}" for i, p in enumerate(ps)}

    def record(updates, names):
        parts = (const(u["field"]) + " " + expr(u["value"], names) for u in updates)
        return "{" + " ".join(parts) + "}"

    for i, h in enumerate(m["helpers"]):
        names = params(h["params"])
        code.append(f"(defn h{i} [{' '.join(names.values())}] {expr(h['body'], names)})")
        helpers[h["name"]] = f"h{i}"
    names = params(m["params"])
    code.append(f"(defn initial [{' '.join(names.values())}]")
    for i, r in enumerate(m["init"]["requires"], 1):
        code.append(f'(when (not {expr(r, names)}) (fail "requirement" {i}))')
    code.append(f"(present {record(m['init']['fields'], names)}))")
    for i, a in enumerate(m["actions"]):
        code.append(f'(defn guard{i} [state input] (and (= (get input "type") '
                    f'{const(a["input"])}) {expr(a["guard"], {})}))')
    code.append("(defn enabled [state input] (setv out [])")
    for i, a in enumerate(m["actions"]):
        code.append(f"(when (guard{i} state input) (.append out {const(a['name'])}))")
    code.append("out)")
    code.append("(defn dispatch [state input]")
    for i, a in enumerate(m["actions"]):
        updates = record(a["update"], {})
        code.append(f"(when (guard{i} state input) (return #((present (| state {updates})) "
                    f"{const(a['name'])})))")
    code.append('(fail "disabled"))')
    code.append("#(initial enabled dispatch))")
    return "\n".join(code), constants


class Machine:
    def __init__(self, ir):
        self.ir = ir
        self.source, pool = emit(ir)
        env = dict(pool=pool, checked=checked, present=present, fail=fail,
                   fallback=lambda v, d: d if v is None else v)
        self._init, self._enabled, self._dispatch = hy.eval(hy.read(self.source), globals=env)
        self.inputs = {i["kind"]: i["fields"] for i in ir["inputs"]}

    def initial(self, *args):
        ps = self.ir["params"]
        padded = args + (None,) * (len(ps) - len(args))
        if len(padded) != len(ps) or not all(accepts(p["type"], x) for p, x in zip(ps, padded)):
            fail("malformed")
        return self._init(*padded)

    def _check(self, state, event):
        if type(event) is not dict or type(event.get("type")) is not str or event["type"] not in self.inputs:
            fail("malformed")
        for row, fields, tag in ((state, self.ir["state"], set()),
                                 (event, self.inputs[event["type"]], {"type"})):
            if type(row) is not dict or row.keys() - tag - {f["name"] for f in fields}:
                fail("malformed")
            for f in fields:
                if not accepts(f["type"], row.get(f["name"])):
                    fail("malformed", f["name"])

    def enabled(self, state, event):
        self._check(state, event)
        return self._enabled(state, event)

    def step_with_action(self, state, event):
        self._check(state, event)
        return self._dispatch(state, event)

    def step(self, state, event):
        return self.step_with_action(state, event)[0]

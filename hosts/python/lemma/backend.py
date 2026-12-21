"""Compile validated IR to Python. Only generated identifiers enter source text."""
from itertools import count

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


def item(q, i, field=None):
    """The item at a one-based index, or a field of it, or None outside it."""
    if not 1 <= i <= len(q):
        return None
    return q[i - 1] if field is None else q[i - 1].get(field)


def remove(q, i):
    return q[:i - 1] + q[i:] if 1 <= i <= len(q) else q


def find(q, test):
    return next((i for i, x in enumerate(q, 1) if test(x)), 0)


def present(record):
    return {k: v for k, v in record.items() if v is not None}


BINARY = {"=": "==", "not=": "!=", "<": "<", "<=": "<=", ">": ">", ">=": ">=", "+": "+", "-": "-"}
CALLS = {"default": "fallback", "length": "len", "item": "item", "remove": "remove"}


def emit(m):
    """Python source for a machine, and the constants it refers to by number."""
    validate("ir", m, None)
    constants, helpers, code = [], {}, []
    fresh = count()

    def const(x):
        if type(x) in (int, bool):
            return f"({x!r})"
        constants.append(x)
        return f"pool[{len(constants)-1}]"

    def expr(e, names):
        op = e["op"]
        if op == "lit":
            return const(e["value"])
        if op == "none":
            return "None"
        if op == "some":
            return expr(e["arg"], names)
        if op in ("state", "input"):
            return f"{op}.get({const(e['field'])})"
        if op == "var":
            return names[e["name"]]
        if op == "queue":
            return "[]"
        args = [expr(x, names) for x in e["args"]]
        if op == "if":
            tests = zip(args[1::2], args[:-1:2])
            return "(" + "".join(f"{yes} if {test} else " for yes, test in tests) + args[-1] + ")"
        if op in ("and", "or"):
            return "(" + f" {op} ".join(args) + ")"
        if op == "not":
            return f"(not {args[0]})"
        if op == "some?":
            return f"({args[0]} is not None)"
        if op in BINARY:
            out = f"({args[0]} {BINARY[op]} {args[1]})"
            return f"checked{out}" if op in "+-" else out
        if op == "push":
            of = e["type"]["of"]
            new = args[1]
            if of["kind"] == "record":
                pairs = (f"{const(f['name'])}: {a}" for f, a in zip(of["fields"], args[1:]))
                new = f"present({{{', '.join(pairs)}}})"
            return f"[*{args[0]}, {new}]"
        if op == "find":
            # Outside values are bound first, so the test is a closed function.
            own, x = e["item"], f"x{next(fresh)}"
            inner = {p["name"]: f"c{next(fresh)}" for p in e["params"]}
            of = e["args"][0]["type"]["of"]
            items = ({f"{own}.{f['name']}": f"{x}.get({const(f['name'])})" for f in of["fields"]}
                     if of["kind"] == "record" else {own: x})
            test = f"lambda {x}: {expr(e['body'], {**inner, **items})}"
            return f"(lambda {', '.join(['q', *inner.values()])}: find(q, {test}))({', '.join(args)})"
        if "field" in e:
            args.append(const(e["field"]))
        return f"{helpers[e['name']] if op == 'call' else CALLS[op]}({', '.join(args)})"

    def emission(x):
        """The output, or None when its condition fails."""
        fields = [dict(field="type", value=dict(op="lit", value=x["kind"])), *x["fields"]]
        out = f"present({record(fields, {})})"
        return f"({out} if {expr(x['when'], {})} else None)" if "when" in x else out

    def params(ps):
        return {p["name"]: f"p{i}" for i, p in enumerate(ps)}

    def record(updates, names):
        return "{" + ", ".join(f"{const(u['field'])}: {expr(u['value'], names)}" for u in updates) + "}"

    for i, h in enumerate(m["helpers"]):
        names = params(h["params"])
        code += [f"def h{i}({', '.join(names.values())}):", f"    return {expr(h['body'], names)}"]
        helpers[h["name"]] = f"h{i}"
    names = params(m["params"])
    code.append(f"def initial({', '.join(names.values())}):")
    for i, r in enumerate(m["init"]["requires"], 1):
        code += [f"    if not {expr(r, names)}:", f"        fail('requirement', {i})"]
    code.append(f"    return present({record(m['init']['fields'], names)})")
    for i, a in enumerate(m["actions"]):
        code += [f"def guard{i}(state, input):",
                 f"    return input['type'] == {const(a['input'])} and {expr(a['guard'], {})}"]
    code += ["def enabled(state, input):", "    out = []"]
    for i, a in enumerate(m["actions"]):
        code += [f"    if guard{i}(state, input):", f"        out.append({const(a['name'])})"]
    code += ["    return out", "def dispatch(state, input):"]
    for i, a in enumerate(m["actions"]):
        parts = [f"present(state | {record(a['update'], {})})", const(a["name"])]
        if "outputs" in m:
            parts.append(f"kept([{', '.join(map(emission, a['emit']))}])")
        code += [f"    if guard{i}(state, input):", f"        return {', '.join(parts)}"]
    code.append("    fail('disabled')")
    return "\n".join(code) + "\n", constants


class Machine:
    def __init__(self, ir):
        self.ir = ir
        self.source, pool = emit(ir)
        env = dict(pool=pool, checked=checked, present=present, fail=fail, item=item, remove=remove,
                   find=find, kept=lambda xs: [x for x in xs if x is not None],
                   fallback=lambda v, d: d if v is None else v)
        exec(compile(self.source, f"<{ir['name']}>", "exec"), env)
        self._init, self._enabled, self._dispatch = env["initial"], env["enabled"], env["dispatch"]
        self.inputs = {i["kind"]: i["fields"] for i in ir["inputs"]}
        self.outputs = {o["kind"]: o["fields"] for o in ir.get("outputs", [])}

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
        """The successor and action name, then a list of outputs if any are declared."""
        self._check(state, event)
        return self._dispatch(state, event)

    def step(self, state, event):
        """The successor alone, or with its outputs if the machine declares any."""
        result, _, *outputs = self.step_with_action(state, event)
        return (result, *outputs) if outputs else result

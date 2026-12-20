"""Infer declaration types and recheck typed IR using the same closed rules."""
from functools import reduce
from .codec import MIN, MAX, raw, require

BOOL, INT, STR, NONE = ({"kind": k} for k in ("bool", "int", "str", "none"))
OPERATORS = set("and or not = not= < <= > >= + - if default some?".split())


def record(x, keys, optional=""):
    required = set(keys.split())
    require(type(x) is dict and required <= x.keys() <= required | set(optional.split()),
            f"expected fields {keys}, got {list(x) if type(x) is dict else type(x)}")
    if "at" in x:
        require(type(x["at"]) is str, "invalid source location")


def seq(xs):
    require(type(xs) is list, "expected sequence")
    return xs


def name(s):
    require(type(s) is str and s, f"invalid name {s!r}")
    return s


def typ(t, inferred=False):
    require(type(t) is dict, "expected type")
    kind = t.get("kind")
    if kind == "option":
        record(t, "kind of")
        require(typ(t["of"], inferred)["kind"] not in ("none", "option"), "nested option")
    elif kind == "enum":
        record(t, "kind values")
        vs = seq(t["values"])
        require(vs and all(type(v) is str for v in vs) and vs == sorted(set(vs), key=raw),
                "bad enum")
    elif inferred and kind == "strlit":
        record(t, "kind value")
        require(type(t["value"]) is str, "string literal expected")
    else:
        record(t, "kind")
        require(kind in ("bool", "str", "int") or (inferred and kind == "none"),
                f"unsupported type {kind}")
    return t


def accepts(t, v):
    kind = t["kind"]
    if kind == "option":
        return v is None or accepts(t["of"], v)
    if kind == "int":
        return type(v) is int and MIN <= v <= MAX
    if kind == "bool":
        return type(v) is bool
    return type(v) is str and (kind == "str" or (kind == "enum" and v in t["values"]))


def index(items, key="name", ordered=False):
    out = {}
    for item in seq(items):
        require(type(item) is dict, f"missing {key}")
        k = name(item.get(key))
        require(k not in out, f"duplicate {key} {k}")
        out[k] = item
    if ordered:
        require(list(out) == sorted(out, key=raw), f"unsorted {key} list")
    return out


def fields(xs, ordered=True):
    out = {}
    for k, f in index(xs, ordered=ordered).items():
        record(f, "name type")
        require(not ordered or k != "type", "reserved input tag")
        out[k] = typ(f["type"])
    return out


def option(t):
    return t if t["kind"] == "option" else {"kind": "option", "of": t}


def members(t):
    return t["values"] if t["kind"] == "enum" else [t["value"]]


def join(a, b):
    if a == b:
        return a
    if a == NONE or b == NONE:
        return option(b if a == NONE else a)
    if "of" in a or "of" in b:
        return option(join(a.get("of", a), b.get("of", b)))
    require({a["kind"], b["kind"]} <= {"enum", "strlit", "str"}, f"unrelated {a} and {b}")
    if STR in (a, b):
        return STR
    return {"kind": "enum", "values": sorted(set(members(a) + members(b)), key=raw)}


def coerce(e, target):
    actual = e["type"]
    if actual == target:
        return e
    if "of" in target:
        location = {"at": e["at"]} if "at" in e else {}
        if actual == NONE:
            return dict(op="none", type=target, **location)
        if "of" not in actual:
            coerce(e, target["of"])
            return dict(op="some", type=target, arg=e, **location)
    require(join(actual, target) == target, f"expected {target}, got {actual}")
    return e


def operation(op, args, helpers):
    ts = [a["type"] for a in args]
    if op in ("and", "or", "not"):
        require((len(ts) == 1 if op == "not" else len(ts) >= 2)
                and all(t == BOOL for t in ts), f"{op} needs booleans")
        return BOOL
    if op in ("+", "-", "<", ">", "<=", ">="):
        require(ts == [INT, INT], f"{op} needs two integers")
        return INT if op in ("+", "-") else BOOL
    if op in ("=", "not="):
        require(len(ts) == 2, "binary equality")
        t = join(*ts)
        require(t != NONE, "untyped absence comparison")
        for a, b in (ts, ts[::-1]):
            a = a.get("of", a)
            if a["kind"] == "enum" and b["kind"] == "strlit":
                require(b["value"] in a["values"], "literal outside enum")
        args[:] = [coerce(e, t) for e in args]
        return BOOL
    if op == "if":
        require(len(ts) >= 3 and len(ts) % 2 and all(t == BOOL for t in ts[:-1:2]),
                "if requires boolean conditions and an else branch")
        t = reduce(join, ts[1::2] + ts[-1:])
        for i in [*range(1, len(ts), 2), -1]:
            args[i] = coerce(args[i], t)
        return t
    if op in ("default", "some?"):
        require(len(ts) == (2 if op == "default" else 1) and "of" in ts[0],
                f"{op} requires an option")
        if op == "some?":
            return BOOL
        args[1] = coerce(args[1], ts[0]["of"])
        return ts[0]["of"]
    require(op in helpers, f"unknown operation or helper {op}")
    h = helpers[op]
    require(len(args) == len(h["params"]), f"wrong arity for {op}")
    args[:] = [coerce(a, p["type"]) for a, p in zip(args, h["params"])]
    return h["type"]


def expression(e, env, helpers):
    require(type(e) is dict, "expected expression")
    op = name(e.get("op"))
    payload = {"lit": "value", "some": "arg", "none": "", "var": "name",
               "state": "field", "input": "field", "call": "name args"}
    record(e, "op " + payload.get(op, "args"), "at type")
    result = e.copy()
    if op == "lit":
        v = e["value"]
        require(type(v) in (int, bool, str), "unsupported literal")
        t = INT if type(v) is int else BOOL if type(v) is bool else dict(kind="strlit", value=v)
    elif op in ("var", "state", "input"):
        k = name(e["name" if op == "var" else "field"])
        require(k in env.get(op, {}), f"unbound {op} {k}")
        t = env[op][k]
    elif op in ("none", "some"):
        t = typ(e.get("type", NONE), True)
        require("of" in t or (op == "none" and t == NONE), "bad option constructor")
        if op == "some":
            arg = expression(e["arg"], env, helpers)
            require(arg["type"]["kind"] not in ("none", "option"), "bad option payload")
            result["arg"] = coerce(arg, t["of"])
    else:
        require(op == "call" or op in OPERATORS, f"unknown expression {op}")
        args = [expression(x, env, helpers) for x in seq(e["args"])]
        fn = name(e["name"]) if op == "call" else op
        require(op != "call" or fn in helpers, f"unknown helper {fn}")
        t = operation(fn, args, helpers)
        result["args"] = args
    result["type"] = t
    return result


def normalize(m):
    record(m, "name state inputs params helpers init actions invariants")
    name(m["name"])
    state = fields(m["state"])
    params = fields(m["params"], False)
    variants, shared, helpers = {}, {}, {}
    for tag, variant in index(m["inputs"], "kind", True).items():
        record(variant, "kind fields")
        variants[tag] = fields(variant["fields"])
        for k, t in variants[tag].items():
            require(shared.setdefault(k, t) == t, f"inconsistent input field {k}")
    index(seq(m["helpers"]) + seq(m["actions"]) + seq(m["invariants"]))
    for h in m["helpers"]:
        record(h, "name params body", "at type")
        require(h["name"] not in OPERATORS, "reserved helper")
        body = expression(h["body"], {"var": fields(h["params"], False)}, helpers)
        helpers[h["name"]] = dict(h, body=body, type=body["type"])

    def assignments(xs, env, initial=False):
        updates = index(xs, "field", True)
        if initial:
            for k, t in state.items():
                require(k in updates or "of" in t, f"missing initial field {k}")
        out = []
        for k, x in updates.items():
            record(x, "field value")
            require(k in state, f"undeclared field {k}")
            out.append(dict(field=k, value=coerce(expression(x["value"], env, helpers), state[k])))
        return out

    def predicate(e, env):
        result = expression(e, env, helpers)
        require(result["type"] == BOOL, "expected boolean predicate")
        return result

    init = m["init"]
    record(init, "requires fields", "at")
    env = {"var": params}
    init = dict(init, requires=[predicate(e, env) for e in seq(init["requires"])],
                fields=assignments(init["fields"], env, True))
    actions, invariants = [], []
    for a in m["actions"]:
        record(a, "name input guard update", "at")
        require(name(a["input"]) in variants, f"undeclared input {a['input']}")
        env = {"state": state, "input": variants[a["input"]]}
        actions.append(dict(a, guard=predicate(a["guard"], env),
                            update=assignments(a["update"], env)))
    require(actions, "no actions")
    for inv in m["invariants"]:
        record(inv, "name expr", "at")
        invariants.append(dict(inv, expr=predicate(inv["expr"], {"state": state})))
    return dict(m, init=init, actions=actions, helpers=list(helpers.values()), invariants=invariants)


def unpack(fs, slots):
    require(len(seq(slots)) == len(fs), "wrong slot count")
    out = {}
    for f, slot in zip(fs, slots):
        if "of" in f["type"]:
            require(len(seq(slot)) <= 1, "invalid option slot")
            if not slot:
                continue
            slot = slot[0]
        require(accepts(f["type"], slot), f"bad value for {f['name']}")
        out[f["name"]] = slot
    return out


def check_trace(data, m):
    record(data, "machine events")
    name(data["machine"])
    if m:
        require(data["machine"] == m["name"], "trace machine mismatch")
        variants = index(m["inputs"], "kind")
        actions = index(m["actions"])
    for e in seq(data["events"]):
        init = "init" in e
        failure = e.get("failure")
        record(e, "init" if init else "pre input args",
               "failure post" if init else "enabled action failure post")
        require(("post" in e) != ("failure" in e), "expected one outcome")
        if failure is not None:
            require(failure in (("requirement", "malformed", "evaluation") if init else
                                ("disabled", "malformed", "evaluation")), "invalid failure")
        for key in ("init", "args", "pre", "post"):
            if key in e:
                for v in seq(e[key]):
                    if type(v) is list:
                        require(len(v) <= 1 and all(type(x) in (bool, int, str) for x in v),
                                "bad option slot")
                    else:
                        require(type(v) in (bool, int, str), "bad scalar slot")
        if not init:
            name(e["input"])
            enabled = seq(e.get("enabled", []))
            require(all(name(a) for a in enabled) and len(enabled) == len(set(enabled)),
                    "bad enabled names")
            if failure:
                require("action" not in e, "action on failure")
                if failure == "disabled":
                    require(e.get("enabled") == [], "disabled input needs empty enabled list")
            else:
                name(e.get("action"))
                if "enabled" in e:
                    require(enabled and enabled[0] == e["action"], "bad action selection")
            if m:
                require(enabled == [a for a in actions if a in enabled], "bad action order")
                for a in enabled or ([e["action"]] if not failure else []):
                    require(a in actions and actions[a]["input"] == e["input"], "bad action")
        if m and failure != "malformed":
            if init:
                unpack(m["params"], e["init"])
            else:
                require(e["input"] in variants, "bad input")
                unpack(m["state"], e["pre"])
                unpack(variants[e["input"]]["fields"], e["args"])
            if "post" in e:
                unpack(m["state"], e["post"])

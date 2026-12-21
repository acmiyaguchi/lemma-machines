"""Infer declaration types and recheck typed IR using the same closed rules."""
from functools import reduce
from .codec import MIN, MAX, encode, raw, require

BOOL, INT, STR, NONE = ({"kind": k} for k in ("bool", "int", "str", "none"))
OPERATORS = set("and or not = not= < <= > >= + - if default some? push remove length".split())


def optional(t):
    return t["kind"] == "option"


def record(x, keys, extra=""):
    required = set(keys.split())
    require(type(x) is dict and required <= x.keys() <= required | set(extra.split()),
            f"expected fields {keys}, got {list(x) if type(x) is dict else type(x)}")
    if "at" in x:
        require(type(x["at"]) is str, "invalid source location")


def seq(xs):
    require(type(xs) is list, "expected sequence")
    return xs


def name(s):
    require(type(s) is str and s, f"invalid name {s!r}")
    return s


def typ(t, inferred=False, queue=False):
    require(type(t) is dict, "expected type")
    kind = t.get("kind")
    if queue and kind == "queue":
        record(t, "kind of")
        of = t["of"]
        if type(of) is dict and of.get("kind") == "record":
            record(of, "kind fields")
            require(fields(of["fields"]), "empty queue item")
        else:
            require(not optional(typ(of)), "optional queue item")
        return t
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
    if kind == "queue":
        return type(v) is list and all(accepts(t["of"], x) for x in v)
    if kind == "record":
        types = {f["name"]: f["type"] for f in t["fields"]}
        return type(v) is dict and v.keys() <= types.keys() and all(
            accepts(u, v.get(k)) for k, u in types.items())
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


def fields(xs, ordered=True, queue=False):
    out = {}
    for k, f in index(xs, ordered=ordered).items():
        record(f, "name type")
        require(not ordered or k != "type", "reserved input tag")
        out[k] = typ(f["type"], queue=queue)
    return out


def option(t):
    return t if optional(t) else {"kind": "option", "of": t}


def members(t):
    return t["values"] if t["kind"] == "enum" else [t["value"]]


def join(a, b):
    if a == b:
        return a
    if a == NONE or b == NONE:
        return option(b if a == NONE else a)
    if optional(a) or optional(b):
        return option(join(a["of"] if optional(a) else a, b["of"] if optional(b) else b))
    require({a["kind"], b["kind"]} <= {"enum", "strlit", "str"}, f"unrelated {a} and {b}")
    if STR in (a, b):
        return STR
    return {"kind": "enum", "values": sorted(set(members(a) + members(b)), key=raw)}


def coerce(e, target):
    actual = e["type"]
    if actual == target:
        return e
    if optional(target):
        location = {"at": e["at"]} if "at" in e else {}
        if actual == NONE:
            return dict(op="none", type=target, **location)
        if not optional(actual):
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
        require(t["kind"] != "queue", "queues cannot be compared")
        for a, b in (ts, ts[::-1]):
            a = a["of"] if optional(a) else a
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
        require(len(ts) == (2 if op == "default" else 1) and optional(ts[0]),
                f"{op} requires an option")
        if op == "some?":
            return BOOL
        args[1] = coerce(args[1], ts[0]["of"])
        return ts[0]["of"]
    if op in ("push", "remove", "length"):
        require(ts and ts[0]["kind"] == "queue", f"{op} requires a queue")
        of = ts[0]["of"]
        want = {"push": [f["type"] for f in of.get("fields", [])] or [of],
                "remove": [INT], "length": []}[op]
        require(len(ts) == len(want) + 1, f"wrong arity for {op}")
        args[1:] = [coerce(a, t) for a, t in zip(args[1:], want)]
        return INT if op == "length" else ts[0]
    require(op in helpers, f"unknown operation or helper {op}")
    h = helpers[op]
    require(len(args) == len(h["params"]), f"wrong arity for {op}")
    args[:] = [coerce(a, p["type"]) for a, p in zip(args, h["params"])]
    return h["type"]


def expression(e, env, helpers):
    require(type(e) is dict, "expected expression")
    op = name(e.get("op"))
    payload = {"lit": "value", "some": "arg", "none": "", "var": "name",
               "state": "field", "input": "field", "call": "name args",
               "find": "args params item body"}
    record(e, "op " + payload.get(op, "args"), "at type" + (" field" if op == "item" else ""))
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
        require(optional(t) or (op == "none" and t == NONE), "bad option constructor")
        if op == "some":
            arg = expression(e["arg"], env, helpers)
            require(arg["type"]["kind"] not in ("none", "option"), "bad option payload")
            result["arg"] = coerce(arg, t["of"])
    elif op == "queue":
        require(e["args"] == [], "queue takes no operands")
        t = typ(e.get("type"), queue=True)
        require(t["kind"] == "queue", "untyped empty queue")
    elif op == "item":
        q, i = result["args"] = [expression(x, env, helpers) for x in seq(e["args"])]
        require(q["type"]["kind"] == "queue" and i["type"] == INT, "item requires a queue and an index")
        t = q["type"]["of"]
        if t["kind"] == "record":
            types = {f["name"]: f["type"] for f in t["fields"]}
            require(e.get("field") in types, "unknown item field")
            t = types[e["field"]]
        else:
            require("field" not in e, "scalar items have no fields")
        t = option(t)
    elif op == "find":
        # The body sees its item and its captured values, and nothing else.
        q, *given = result["args"] = [expression(x, env, helpers) for x in seq(e["args"])]
        require(q["type"]["kind"] == "queue", "find requires a queue")
        of, own = q["type"]["of"], name(e["item"])
        params = fields(e["params"], False, True)
        require([encode(a["type"]) for a in given] == [encode(p) for p in params.values()],
                "captured values differ from their parameters")
        items = ({f"{own}.{f['name']}": f["type"] for f in of["fields"]}
                 if of["kind"] == "record" else {own: of})
        require(not params.keys() & items.keys(), "captured name hides the item")
        result["body"] = expression(e["body"], {"var": {**params, **items}}, helpers)
        require(result["body"]["type"] == BOOL, "find requires a boolean condition")
        t = INT
    else:
        require(op == "call" or op in OPERATORS, f"unknown expression {op}")
        args = [expression(x, env, helpers) for x in seq(e["args"])]
        fn = name(e["name"]) if op == "call" else op
        require(op != "call" or fn in helpers, f"unknown helper {fn}")
        t = operation(fn, args, helpers)
        result["args"] = args
    result["type"] = t
    return result


def has_queue(fs):
    return any(f["type"]["kind"] == "queue" for f in fs)


def queues(m):
    """Whether any field, output or helper holds a queue, which needs version 3."""
    return (has_queue(m["state"]) or any(has_queue(o["fields"]) for o in m.get("outputs", []))
            or any(has_queue(h["params"]) or h["type"]["kind"] == "queue" for h in m["helpers"]))


def variants(xs, what, queue):
    """Fields by tag. One record holds all of them, so a name has one type."""
    out, shared = {}, {}
    for tag, variant in index(xs, "kind", True).items():
        record(variant, "kind fields")
        out[tag] = fields(variant["fields"], queue=queue)
        for k, t in out[tag].items():
            require(shared.setdefault(k, t) == t, f"inconsistent {what} field {k}")
    return out


def normalize(m):
    record(m, "name state inputs params helpers init actions invariants", "outputs")
    name(m["name"])
    state = fields(m["state"], queue=True)
    params = fields(m["params"], False)
    inputs, helpers = variants(m["inputs"], "input", False), {}
    outputs = variants(m["outputs"], "output", True) if "outputs" in m else None
    require(outputs != {}, "empty outputs")
    index(seq(m["helpers"]) + seq(m["actions"]) + seq(m["invariants"]))
    for h in m["helpers"]:
        record(h, "name params body", "at type")
        require(h["name"] not in OPERATORS, "reserved helper")
        body = expression(h["body"], {"var": fields(h["params"], False, True)}, helpers)
        helpers[h["name"]] = dict(h, body=body, type=body["type"])

    def assignments(xs, env, target, initial=False):
        updates = index(xs, "field", True)
        if initial:
            for k, t in target.items():
                require(k in updates or optional(t), f"missing initial field {k}")
        out = []
        for k, x in updates.items():
            record(x, "field value")
            require(k in target, f"undeclared field {k}")
            out.append(dict(field=k, value=coerce(expression(x["value"], env, helpers), target[k])))
        return out

    def emission(x, env):
        record(x, "kind fields", "when")
        require(name(x["kind"]) in outputs, f"undeclared output {x['kind']}")
        target = outputs[x["kind"]]
        out = dict(x, fields=assignments(x["fields"], env, target))
        require(len(out["fields"]) == len(target), "an emission must set every field")
        return dict(out, when=predicate(x["when"], env)) if "when" in x else out

    def predicate(e, env):
        result = expression(e, env, helpers)
        require(result["type"] == BOOL, "expected boolean predicate")
        return result

    init = m["init"]
    record(init, "requires fields", "at")
    env = {"var": params}
    init = dict(init, requires=[predicate(e, env) for e in seq(init["requires"])],
                fields=assignments(init["fields"], env, state, True))
    actions, invariants = [], []
    for a in m["actions"]:
        record(a, "name input guard update" + (" emit" if outputs else ""), "at")
        require(name(a["input"]) in inputs, f"undeclared input {a['input']}")
        env = {"state": state, "input": inputs[a["input"]]}
        out = dict(a, guard=predicate(a["guard"], env), update=assignments(a["update"], env, state))
        actions.append(dict(out, emit=[emission(x, env) for x in seq(a["emit"])]) if outputs else out)
    require(actions, "no actions")
    for inv in m["invariants"]:
        record(inv, "name expr", "at")
        invariants.append(dict(inv, expr=predicate(inv["expr"], {"state": state})))
    return dict(m, init=init, actions=actions, helpers=list(helpers.values()), invariants=invariants)


def items(t, xs, convert):
    """The items of a queue, each record converted to or from its slots."""
    return [convert(t["of"]["fields"], x) for x in xs] if t["of"]["kind"] == "record" else xs


def pack(fs, row):
    """Values in declaration order: an option as a sequence of at most one."""
    out = []
    for f in fs:
        k, t = f["name"], f["type"]
        if optional(t):
            out.append([row[k]] if k in row else [])
        else:
            out.append({"queue": items(t, row[k], pack)} if t["kind"] == "queue" else row[k])
    return out


def unpack(fs, slots):
    require(len(seq(slots)) == len(fs), "wrong slot count")
    out = {}
    for f, slot in zip(fs, slots):
        if f["type"]["kind"] == "queue":
            record(slot, "queue")
            slot = items(f["type"], seq(slot["queue"]), unpack)
        if optional(f["type"]):
            require(len(seq(slot)) <= 1, "invalid option slot")
            if not slot:
                continue
            slot = slot[0]
        require(accepts(f["type"], slot), f"bad value for {f['name']}")
        out[f["name"]] = slot
    return out


def queue_slot(slots):
    return any(type(x) is dict for x in slots)


def check_slots(xs, nested=False):
    for x in seq(xs):
        if type(x) is dict:
            require(not nested, "nested queue slot")
            record(x, "queue")
            for item in seq(x["queue"]):
                check_slots(item if type(item) is list else [item], True)
        elif type(x) is list:
            require(len(x) <= 1 and all(type(v) in (bool, int, str) for v in x), "bad option slot")
        else:
            require(type(x) in (bool, int, str), "bad scalar slot")


def version(kind, data):
    """The one version a document may use."""
    if kind == "ir":
        return 3 if queues(data) else 2 if "outputs" in data else 1
    rows = [e.get(k, []) for e in data["events"] for k in ("pre", "post")]
    rows += [o["args"] for e in data["events"] for o in e.get("outputs", [])]
    return 3 if any(map(queue_slot, rows)) else 2 if any("outputs" in e for e in data["events"]) else 1


def check_trace(data, m):
    record(data, "machine events")
    name(data["machine"])
    if m:
        require(data["machine"] == m["name"], "trace machine mismatch")
        inputs = index(m["inputs"], "kind")
        actions = index(m["actions"])
    for e in seq(data["events"]):
        init = "init" in e
        failure = e.get("failure")
        record(e, "init" if init else "pre input args",
               "failure post" if init else "enabled action failure post outputs")
        require(("post" in e) != ("failure" in e), "expected one outcome")
        if failure is not None:
            require(failure in (("requirement", "malformed", "evaluation") if init else
                                ("disabled", "malformed", "evaluation")), "invalid failure")
        for key in ("init", "args", "pre", "post"):
            if key in e:
                check_slots(e[key])
        require("outputs" not in e or "failure" not in e, "outputs on failure")
        for o in seq(e.get("outputs", [])):
            record(o, "kind args")
            name(o["kind"])
            check_slots(o["args"])
        if m and not init and "post" in e:
            require(("outputs" in e) == ("outputs" in m), "outputs differ from the machine's")
            declared = index(m.get("outputs", []), "kind")
            for o in e.get("outputs", []):
                require(o["kind"] in declared, f"undeclared output {o['kind']}")
                unpack(declared[o["kind"]]["fields"], o["args"])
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
                require(e["input"] in inputs, "bad input")
                unpack(m["state"], e["pre"])
                unpack(inputs[e["input"]]["fields"], e["args"])
            if "post" in e:
                unpack(m["state"], e["post"])

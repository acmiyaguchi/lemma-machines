"""Rewrite surface forms to the normalized IR, by the rules of the Fennel host.

Records, arrays, names, constants, ranges and decision trees disappear here. The
Fennel elaborator (hosts/fennel/src/lemma-machines/ir.fnl) is a separate
implementation, and conformance/ requires both to produce the same bytes.
Generated helper names are therefore part of the contract.
"""
from .codec import MAX, MIN, raw
from .forms import Call, Lit, Rec, Sym, Text, Vec, head

INT, BOOL, STR, NONE, EMPTY = ({"kind": k} for k in ("int", "bool", "str", "none", "empty"))
BLOCK = 50  # the widest generated lookup
COMPARE = ("<", "<=", ">", ">=")
OPPOSITE = {"=": "not=", "not=": "=", "<": ">=", ">=": "<", ">": "<=", "<=": ">"}


def fail(at, message):
    raise ValueError(f"{at}: {message}")


# ----- Types

def enum(values):
    return {"kind": "enum", "values": sorted(set(values), key=raw)}


def strlit(value):
    return {"kind": "strlit", "value": value}


def option(t):
    return {"kind": "option", "of": t}


def array(size, of, keys=None):
    return {"kind": "array", "size": size, "of": of, "keys": keys}


def show(t):
    kind = t["kind"]
    if kind == "enum":
        return "(enum " + " ".join(":" + v for v in t["values"]) + ")"
    if kind in ("option", "queue"):
        return f"({kind} {show(t['of'])})"
    if kind == "strlit":
        return '"' + t["value"] + '"'
    if kind == "array":
        size = show(enum(t["keys"])) if t["keys"] else t["size"]
        return f"(array {size} {show(t['of'])})"
    if kind == "record":
        return "{" + " ".join(f":{f['name']} {show(f['type'])}" for f in t["fields"]) + "}"
    return "an empty queue" if kind == "empty" else kind


def same(a, b):
    return show(a) == show(b)


def stringy(t):
    return t["kind"] in ("str", "enum", "strlit")


def possible(t):
    """The strings a type can hold, or None when any string may occur."""
    return {"strlit": lambda: [t["value"]], "enum": lambda: t["values"]}.get(t["kind"], lambda: None)()


def join(a, b):
    """The least type covering a and b, or None when they are unrelated."""
    ka, kb = a["kind"], b["kind"]
    if same(a, b):
        return a
    if {ka, kb} == {"empty", "queue"}:
        return b if ka == "empty" else a
    if ka == kb == "array":
        t = join(a["of"], b["of"]) if a["size"] == b["size"] else None
        return t and array(a["size"], t, a["keys"] or b["keys"])
    if ka == kb == "record":
        if [f["name"] for f in a["fields"]] != [f["name"] for f in b["fields"]]:
            return None
        types = [join(f["type"], g["type"]) for f, g in zip(a["fields"], b["fields"])]
        if None in types:
            return None
        return {"kind": "record",
                "fields": [dict(name=f["name"], type=t) for f, t in zip(a["fields"], types)]}
    if ka == "none" or kb == "none":
        t = b if ka == "none" else a
        return t if t["kind"] == "option" else option(t)
    if ka == "option" or kb == "option":
        t = join(a["of"] if ka == "option" else a, b["of"] if kb == "option" else b)
        return t and option(t)
    if stringy(a) and stringy(b):
        return STR if "str" in (ka, kb) else enum(possible(a) + possible(b))
    return None


def assignable(target, t):
    kind = target["kind"]
    if kind == "option":
        return t["kind"] == "none" or assignable(target["of"], t["of"] if t["kind"] == "option" else t)
    if kind == "queue" and t["kind"] == "empty":
        return True
    if kind == "str":
        return stringy(t)
    if kind == "enum" and t["kind"] in ("enum", "strlit"):
        return set(possible(t)) <= set(target["values"])
    return same(target, t)


# ----- Nodes. vector and fields exist only during elaboration.

def node(op, args, t, at):
    return {"op": op, "args": args, "type": t, "at": at}


def lit(value, at):
    t = BOOL if type(value) is bool else INT if type(value) is int else strlit(value)
    return {"op": "lit", "value": value, "type": t, "at": at}


def var(name, t, at):
    return {"op": "var", "name": name, "type": t, "at": at}


def vector(items, of, at, keys=None):
    return {"op": "vector", "items": items, "type": array(len(items), of, keys), "at": at}


def struct(items, t, at):
    return {"op": "fields", "items": items, "type": t, "at": at}


def composite(e):
    return e["op"] in ("vector", "fields")


def coerce(e, target, at, what):
    """Check that e fits target and make option construction explicit."""
    t = e["type"]
    if not assignable(target, t):
        fail(at, f"{what} expects {show(target)}, got {show(t)}")
    if target["kind"] == "option" and t["kind"] == "none":
        return {"op": "none", "type": target, "at": e["at"]}
    if target["kind"] == "option" and t["kind"] != "option":
        return {"op": "some", "arg": e, "type": target, "at": e["at"]}
    if t["kind"] == "empty":
        return node("queue", [], target, e["at"])
    return e


def fit(e, target, at, what):
    """Coerce e, filling every element of an array from one scalar."""
    kind = target["kind"]
    if kind == "record":
        if e["op"] != "fields":
            fail(at, f"{what} expects {show(target)}, got {show(e['type'])}")
        items = {}
        for f in target["fields"]:
            name, t = f["name"], f["type"]
            if name in e["items"]:
                items[name] = fit(e["items"][name], t, at, f"{what} {name}")
            elif t["kind"] == "option":
                items[name] = {"op": "none", "type": t, "at": at}
            else:
                fail(at, f"{what} must set {name}")
        for name in e["items"]:
            if name not in items:
                fail(at, f"{what} has no field {name}")
        return struct(items, target, at)
    if kind != "array":
        return coerce(e, target, at, what)
    keys, of = target["keys"], target["of"]
    if keys and e["op"] == "fields" and set(e["items"]) <= set(keys):
        for k in keys:
            if k not in e["items"]:
                fail(at, f"{what} must set {k}")
        return vector([fit(e["items"][k], of, at, what) for k in keys], of, at, keys)
    if e["op"] == "vector":
        if target["size"] != len(e["items"]):
            fail(at, f"{what} expects {show(target)}, got {show(e['type'])}")
        return vector([fit(x, of, at, what) for x in e["items"]], of, at, keys)
    return vector([fit(e, of, at, what) for _ in range(target["size"])], of, at, keys)


def element(t, i, nested):
    return "-" + t["keys"][i] if t["keys"] else f"-{i + 1}" if nested else str(i + 1)


def flatten(name, t, path=()):
    """The scalar fields of a declared field: succ becomes succ1-1 and so on."""
    if t["kind"] == "array":
        for i in range(t["size"]):
            yield from flatten(name + element(t, i, bool(path)), t["of"], (*path, i))
    elif t["kind"] == "record":
        for f in t["fields"]:
            yield from flatten(f"{name}-{f['name']}", f["type"], (*path, f["name"]))
    else:
        yield name, t, path


def reference(op, name, t, at, nested=False):
    """A declared field, element by element for an array or record."""
    if t["kind"] == "array":
        return vector([reference(op, name + element(t, i, nested), t["of"], at, True)
                       for i in range(t["size"])], t["of"], at, t["keys"])
    if t["kind"] == "record":
        return struct({f["name"]: reference(op, f"{name}-{f['name']}", f["type"], at, True)
                       for f in t["fields"]}, t, at)
    return var(name, t, at) if op == "var" else {"op": op, "field": name, "type": t, "at": at}


def scalars(e):
    if e["op"] == "vector":
        for x in e["items"]:
            yield from scalars(x)
    elif e["op"] == "fields":
        for f in e["type"]["fields"]:
            yield from scalars(e["items"][f["name"]])
    else:
        yield e


def flat_fields(fields, at, what):
    out, seen = [], set()
    for f in fields:
        for name, t, _ in flatten(f["name"], f["type"]):
            if name in seen:
                fail(at, f"{what} {name} is declared twice after expanding arrays")
            seen.add(name)
            out.append(dict(name=name, type=t))
    return out


def by_name(fields):
    return {f["name"]: f["type"] for f in fields}


def in_order(fields, key="name"):
    return sorted(fields, key=lambda f: raw(f[key]))


# ----- Names and constants

def sym_name(x, at, what):
    if type(x) is not Sym:
        fail(at, f"{what} must be a symbol")
    return ".".join(x.parts)


def binder(x, at, what, form):
    name = sym_name(x, at, what)
    if name == "nil" or "." in name or "&" in name:
        fail(at, f"{form} cannot bind {name}")
    return name


def entries(rec, at):
    out = dict(rec.entries)
    if len(out) != len(rec.entries):
        fail(at, "duplicate record key")
    return sorted(out.items(), key=lambda kv: raw(kv[0]))


def bind_static(env, name, value):
    """env with name standing for a known value, hiding any let of that name."""
    return dict(env, consts={**env["consts"], name: value}, lets={**env["lets"], name: None})


def is_int(x):
    return type(x) is int


def static(x, env):
    """The value of a form built from constants and literals, and whether it
    mentions a constant or index. The value is None when it is not static."""
    if type(x) is Lit:
        return (None if type(x.value) is str else x.value), False
    if type(x) is Sym:
        name = ".".join(x.parts)
        if env["lets"].get(name) is not None:
            return None, False
        v = env["consts"].get(name)
        return v, v is not None
    op = head(x)
    if op is None or op in env["helpers"]:
        return None, False
    args, used = x.items[1:], False
    if op in ("and", "or"):
        out = op == "and"
        for a in args:
            v, touched = static(a, env)
            used = used or touched
            out = v if type(v) is bool else None
            if out is None or out != (op == "and"):
                break
        return (out if len(args) > 1 else None), used
    if op == "if":
        if len(args) < 3 or len(args) % 2 == 0:
            return None, used
        for i in range(0, len(args), 2):
            c, touched = static(args[i], env)
            used = used or touched
            if i == len(args) - 1:
                return c, used
            if c is True:
                v, more = static(args[i + 1], env)
                return v, used or more
            if c is not False:
                return None, used
    if op == "not" and args:
        v, touched = static(args[0], env)
        return (not v if len(args) == 1 and type(v) is bool else None), touched
    if len(args) != 2:
        return None, False
    (a, ta), (b, tb) = static(args[0], env), static(args[1], env)
    v = None
    if a is None or b is None:
        pass
    elif op in ("=", "not=") and type(a) is type(b):
        v = (a == b) == (op == "=")
    elif is_int(a) and is_int(b):
        v = {"<": lambda: a < b, "<=": lambda: a <= b, ">": lambda: a > b, ">=": lambda: a >= b,
             "+": lambda: a + b, "-": lambda: a - b, "*": lambda: a * b,
             "min": lambda: min(a, b), "max": lambda: max(a, b)}.get(op, lambda: None)()
        if is_int(v) and not MIN <= v <= MAX:
            v = None  # overflow belongs to run time, where it is defined
    return v, ta or tb


def constant(x, env, kind, at, what):
    v, _ = static(x, env)
    if type(v) is not kind:
        fail(at, f"{what} must be a constant {'int' if kind is int else 'boolean'}")
    return v


def ranges(seq, env, at):
    """env extended for each choice of [i lo hi ... :when test]."""
    if type(seq) is not Vec or len(seq.items) < 3:
        fail(at, "for needs [index low high ...]")
    items = seq.items

    def go(p, env):
        if p == len(items):
            yield env
        elif type(items[p]) is Lit and items[p].value == "when":
            if len(items) != p + 2:
                fail(at, ":when takes one condition and comes last")
            if constant(items[p + 1], env, bool, at, ":when"):
                yield env
        else:
            name = binder(items[p], at, "for index", "for")
            if p + 2 >= len(items):
                fail(at, "for needs [index low high ...]")
            low, high = (constant(items[p + k], env, int, at, "for bound") for k in (1, 2))
            for i in range(low, high + 1):
                yield from go(p + 3, bind_static(env, name, i))
    yield from go(0, env)


def label(x, env, at, what):
    """A tag, or parts joined with hyphens ([...]) or nothing between them."""
    if type(x) in (Vec, Text):
        return ("-" if type(x) is Vec else "").join(
            p.value if type(p) is Lit and type(p.value) is str else
            str(constant(p, env, int, at, what + " part")) for p in x.items)
    if type(x) is Lit and type(x.value) is str:
        return x.value
    fail(at, f"{what} must be a keyword")


def named(x, env, at, what):
    return label(x, env, at, what) if type(x) in (Vec, Text) else sym_name(x, at, what)


# ----- Expressions

def expect(e, t, at, what):
    if not same(e["type"], t):
        fail(at, f"{what} expects {show(t)}, got {show(e['type'])}")
    return e


def comparison(op, a, b, at):
    t = join(a["type"], b["type"])
    if t is None or t["kind"] == "none":
        fail(at, f"cannot compare {show(a['type'])} with {show(b['type'])}")
    if t["kind"] in ("queue", "empty"):
        fail(at, "queues cannot be compared, but their lengths and items can")
    for x, y in ((a["type"], b["type"]), (b["type"], a["type"])):
        x = x["of"] if x["kind"] == "option" else x
        if x["kind"] == "enum" and y["kind"] == "strlit" and y["value"] not in x["values"]:
            fail(at, f'"{y["value"]}" is not one of {show(x)}')
    return node(op, [coerce(a, t, at, op), coerce(b, t, at, op)], BOOL, at)


def resolve(x, env):
    at, parts = x.at, x.parts
    name, root = ".".join(parts), parts[0]
    lets, consts, dotted = env["lets"], env["consts"], len(parts) > 1

    def follow(e, first):
        for i in range(first, len(parts)):
            if e["op"] != "fields" or parts[i] not in e["items"]:
                fail(at, f"{'.'.join(parts[:i])} has no field {parts[i]}")
            e = e["items"][parts[i]]
        return e

    if name == "nil":
        return {"op": "none", "type": NONE, "at": at}
    if lets.get(name) is not None:
        return lets[name]
    if consts.get(name) is not None:
        return lit(consts[name], at)
    if dotted and lets.get(root) is not None and lets[root]["op"] == "fields":
        return follow(lets[root], 1)
    if dotted and root in env["vars"]:
        return follow(reference("var", root, env["vars"][root], at), 1)
    if dotted and root in ("state", "input"):
        fields = env.get(root)
        if fields is None:
            fail(at, f"{root} is not available here")
        if parts[1] not in fields:
            if root == "state" and parts[1] in env["check_only"]:
                fail(at, f"state field {parts[1]} exists only while checking")
            fail(at, f"undeclared state field {parts[1]}" if root == "state" else
                 f"input {env['kind']} has no field {parts[1]}")
        return follow(reference(root, parts[1], fields[parts[1]], at), 2)
    if name in env["vars"]:
        return reference("var", name, env["vars"][name], at)
    fail(at, f"unknown name {name}")


def bind(seq, env, at):
    """env extended with the [name expr ...] bindings of a let, in order."""
    if type(seq) is not Vec:
        fail(at, "let bindings must be a [name value ...] sequence")
    if not seq.items or len(seq.items) % 2:
        fail(at, "let bindings come in name/value pairs")
    for name, form in zip(seq.items[::2], seq.items[1::2]):
        name = binder(name, at, "let name", "let")
        v, touched = static(form, env)
        known = v if touched else None
        value = elab(form, env) if known is None else None
        env = dict(env, lets={**env["lets"], name: value}, consts={**env["consts"], name: known})
    return env


def branch(conditions, nodes, t, at, what):
    """One if per scalar of type t. The conditions are shared, not repeated."""
    if not conditions:
        return fit(nodes[0], t, at, what)
    if t["kind"] in ("array", "record"):
        nodes = [fit(n, t, at, what) for n in nodes]
        if t["kind"] == "array":
            return vector([branch(conditions, [n["items"][i] for n in nodes], t["of"], at, what)
                           for i in range(t["size"])], t["of"], at, t["keys"])
        return struct({f["name"]: branch(conditions, [n["items"][f["name"]] for n in nodes],
                                         f["type"], at, what) for f in t["fields"]}, t, at)
    args = []
    for c, n in zip(conditions, nodes):
        args += [c, coerce(n, t, at, what)]
    return node("if", [*args, coerce(nodes[-1], t, at, what)], t, at)


def generated(env, at, key, base, params, t, args, body):
    """A call of a generated helper, built once per machine."""
    name = env["lift"](key, base, lambda name: dict(
        name=name, params=[dict(name=n, type=p) for n, p in params], body=body(), type=t, at=at))
    return dict(node("call", args, t, at), name=name)


def lookup(items, t, index, fallback, env, at):
    """Element index of scalar nodes, or the fallback outside their range."""
    size = len(items)
    if size > BLOCK:
        parts = []
        for first in range(1, size + 1, BLOCK):
            last = min(size, first + BLOCK - 1)
            shifted = index if first == 1 else node("-", [index, lit(first - 1, at)], INT, at)
            if last < size:
                parts.append(node("<=", [index, lit(last, at)], BOOL, at))
            parts.append(lookup(items[first - 1:last], t, shifted, fallback, env, at))
        return node("if", parts, t, at)
    params = [("index", INT), ("fallback", t)] + [(f"v{i + 1}", t) for i in range(size)]

    def body():
        parts = []
        for i in range(1, size + 1):
            parts += [node("=", [var("index", INT, at), lit(i, at)], BOOL, at), var(f"v{i}", t, at)]
        return node("if", [*parts, var("fallback", t, at)], t, at)
    return generated(env, at, f"at-{size}-{show(t)}", f"at-{size}", params, t,
                     [index, fallback, *(coerce(x, t, at, "at") for x in items)], body)


def times(k, e, env, at):
    """k * e by doubling, so a partial sum overflows only when the product does."""
    x = var("x", INT, at)

    def make(key, arg, body):
        return generated(env, at, f"times{key}", f"times-{key}", [("x", INT)], INT, [arg], body)
    if k < 0:
        return times(-k, make("minus", e, lambda: node("-", [lit(0, at), x], INT, at)), env, at)
    if k == 0:
        return make(0, e, lambda: node("-", [x, x], INT, at))
    if k == 1:
        return e
    if k == 2:
        return make(2, e, lambda: node("+", [x, x], INT, at))

    def body():
        double = times(2, times(k // 2, x, env, at), env, at)
        return node("+", [double, x], INT, at) if k % 2 else double
    return make(k, e, body)


def product(x, env):
    at = x.at
    if len(x.items) != 3:
        fail(at, "* takes two operands")
    a, b = static(x.items[1], env)[0], static(x.items[2], env)[0]
    k, other = (a, x.items[2]) if is_int(a) else (b, x.items[1])
    if not is_int(k):
        fail(at, "* needs a constant int operand")
    if k == MIN:
        fail(at, "constant operand of * is too large")
    return times(k, expect(elab(other, env), INT, at, "*"), env, at)


def extreme(op, x, env):
    at = x.at
    if len(x.items) < 3:
        fail(at, f"{op} needs at least two operands")
    out, *rest = [expect(elab(a, env), INT, at, op) for a in x.items[1:]]
    a, b = var("a", INT, at), var("b", INT, at)
    for e in rest:
        out = generated(env, at, op, op + "-of-2", [("a", INT), ("b", INT)], INT, [out, e],
                        lambda: node("if", [node("<" if op == "min" else ">", [a, b], BOOL, at), a, b],
                                     INT, at))
    return out


def tally(x, env):
    at = x.at
    if len(x.items) != 2:
        fail(at, "count takes one bool array")
    ones = [generated(env, at, "one", "one-if", [("b", BOOL)], INT,
                      [expect(e, BOOL, at, "count element")],
                      lambda: node("if", [var("b", BOOL, at), lit(1, at), lit(0, at)], INT, at))
            for e in scalars(array_arg(x, env, "count"))]

    def total(i, j):  # balanced, to match the Fennel host's shallow sums
        if i == j:
            return ones[i - 1]
        middle = (i + j) // 2
        return node("+", [total(i, middle), total(middle + 1, j)], INT, at)
    return total(1, len(ones))


def first_index(x, env):
    at = x.at
    if len(x.items) != 4:
        fail(at, "first takes a range, a condition and a fallback")
    _, seq, test, fallback = x.items
    if type(seq) is not Vec or not (len(seq.items) == 3 or
                                   (len(seq.items) > 3 and seq.items[3] == Lit("when", seq.items[3].at))):
        fail(at, "first takes one [index low high] range")
    parts = []
    for inner in ranges(seq, env, at):
        parts += [expect(elab(test, inner), BOOL, at, "first condition"),
                  lit(inner["consts"][".".join(seq.items[0].parts)], at)]
    parts.append(expect(elab(fallback, env), INT, at, "first fallback"))
    return parts[0] if len(parts) == 1 else node("if", parts, INT, at)


# ----- Arrays

def array_arg(x, env, op):
    a = elab(x.items[1], env)
    if a["op"] != "vector":
        fail(x.at, f"{op} expects an array, got {show(a['type'])}")
    return a


def key_tests(keys, form, env, at, op):
    """The position of a literal name or None, the tests for each name the
    index may have, and whether those cover its type."""
    index = elab(form, env)
    names = possible(index["type"])
    if not stringy(index["type"]):
        fail(at, f"{op} index expects {show(enum(keys))}, got {show(index['type'])}")
    if index["op"] == "lit":
        if index["value"] not in keys:
            fail(at, f'"{index["value"]}" is not one of {show(enum(keys))}')
        return keys.index(index["value"]), [], True
    tests = [(i, comparison("=", index, lit(k, at), at)) for i, k in enumerate(keys)
             if names is None or k in names]
    return None, tests, names is not None and set(names) <= set(keys)


def read_at(x, env):
    at = x.at
    if len(x.items) not in (3, 4):
        fail(at, "at takes an array, an index and an optional fallback")
    a = elab(x.items[1], env)
    if a["type"]["kind"] == "queue":
        return item_at(a, x, env)
    if a["op"] != "vector":
        fail(at, f"at expects an array, got {show(a['type'])}")
    items, t, keys = a["items"], a["type"]["of"], a["type"]["keys"]
    given = x.items[3] if len(x.items) == 4 else None

    def alternative():
        return given and fit(elab(given, env), t, at, "at fallback")
    if keys:
        known, tests, total = key_tests(keys, x.items[2], env, at, "at")
        fallback = alternative()
        if known is not None:
            return items[known]
        if not fallback and not total:
            fail(at, "an index that may be another name needs a fallback")
        nodes = [items[i] for i, _ in tests] + ([fallback] if fallback else [])
        conditions = [test for _, test in (tests if fallback else tests[:-1])]
        return branch(conditions, nodes, t, at, "at")
    i, _ = static(x.items[2], env)
    fallback = alternative()
    if is_int(i):
        if 1 <= i <= len(items):
            return items[i - 1]
        return fallback or fail(at, f"index {i} is outside 1 to {len(items)}")
    index = expect(elab(x.items[2], env), INT, at, "at index")
    if not fallback:
        fail(at, "a computed index needs a fallback")

    def pick(items, fallback, t):
        if t["kind"] == "array":
            return vector([pick([e["items"][k] for e in items], fallback["items"][k], t["of"])
                           for k in range(t["size"])], t["of"], at, t["keys"])
        if t["kind"] == "record":
            return struct({f["name"]: pick([e["items"][f["name"]] for e in items],
                                           fallback["items"][f["name"]], f["type"])
                           for f in t["fields"]}, t, at)
        return lookup(items, t, index, fallback, env, at)
    return pick(items, fallback, t)


def write_at(x, env):
    at = x.at
    if len(x.items) != 4:
        fail(at, "put takes an array, an index and a value")
    a = array_arg(x, env, "put")
    items, t, keys = a["items"], a["type"]["of"], a["type"]["keys"]
    value = fit(elab(x.items[3], env), t, at, "put value")
    if keys:
        known, tests, _ = key_tests(keys, x.items[2], env, at, "put")
        tests = dict(tests)
        return vector([value if i == known else
                       branch([tests[i]], [value, e], t, at, "put") if i in tests else e
                       for i, e in enumerate(items)], t, at, keys)
    i, _ = static(x.items[2], env)
    if is_int(i):
        if not 1 <= i <= len(items):
            fail(at, f"index {i} is outside 1 to {len(items)}")
        return vector([value if k == i else e for k, e in enumerate(items, 1)], t, at)
    index = expect(elab(x.items[2], env), INT, at, "put index")
    return vector([branch([node("=", [index, lit(k, at)], BOOL, at)], [value, e], t, at, "put")
                   for k, e in enumerate(items, 1)], t, at)


def same_elements(a, b, at):
    args = []

    def go(a, b):
        if a["op"] == b["op"] == "vector" and len(a["items"]) == len(b["items"]):
            for x, y in zip(a["items"], b["items"]):
                go(x, y)
        elif a["op"] == b["op"] == "fields" and join(a["type"], b["type"]):
            for f in a["type"]["fields"]:
                go(a["items"][f["name"]], b["items"][f["name"]])
        else:
            args.append(comparison("=", a, b, at))
    go(a, b)
    return args[0] if len(args) == 1 else node("and", args, BOOL, at)


# ----- Queues

def queue_arg(form, env, at, op):
    q = elab(form, env)
    if q["type"]["kind"] != "queue":
        fail(at, f"{op} expects a queue, got {show(q['type'])}")
    return q


def item_at(q, x, env):
    at, of = x.at, q["type"]["of"]
    i = expect(elab(x.items[2], env), INT, at, "at index")
    fallback = fit(elab(x.items[3], env), of, at, "at fallback") if len(x.items) == 4 else None

    def read(field, t, other):
        e = node("item", [q, i], t if t["kind"] == "option" else option(t), at)
        if field is not None:
            e["field"] = field
        if other is None:
            return e
        if t["kind"] != "option":
            return node("default", [e, other], t, at)
        inside = node("and", [node(">=", [i, lit(1, at)], BOOL, at),
                              node("<=", [i, node("length", [q], INT, at)], BOOL, at)], BOOL, at)
        return node("if", [inside, e, other], t, at)
    if of["kind"] != "record":
        return read(None, of, fallback)
    items = {f["name"]: read(f["name"], f["type"], fallback and fallback["items"][f["name"]])
             for f in of["fields"]}
    return struct(items, {"kind": "record",
                          "fields": [dict(name=f["name"], type=items[f["name"]]["type"])
                                     for f in of["fields"]]}, at)


def push(x, env):
    at = x.at
    if len(x.items) != 3:
        fail(at, "push takes a queue and an item")
    q, item = elab(x.items[1], env), elab(x.items[2], env)

    def stored(t):  # a literal string is stored as any string
        if t["kind"] == "strlit":
            return STR
        if t["kind"] == "record":
            return {"kind": "record", "fields": [dict(name=f["name"], type=stored(f["type"]))
                                                 for f in t["fields"]]}
        if t["kind"] not in ("int", "bool", "str", "enum", "option"):
            fail(at, f"a new queue cannot hold {show(t)}")
        return t
    if q["type"]["kind"] == "empty":
        q = coerce(q, {"kind": "queue", "of": stored(item["type"])}, at, "push")
    elif q["type"]["kind"] != "queue":
        fail(at, f"push expects a queue, got {show(q['type'])}")
    return node("push", [q, *scalars(fit(item, q["type"]["of"], at, "push item"))], q["type"], at)


def remove(x, env):
    at = x.at
    if len(x.items) != 3:
        fail(at, "remove takes a queue and an index")
    q = queue_arg(x.items[1], env, at, "remove")
    return node("remove", [q, expect(elab(x.items[2], env), INT, at, "remove index")], q["type"], at)


def capture(body, own):
    """body with every outside name turned into a parameter."""
    params, args, known, copies = [], [], {}, {}

    def walk(e):
        if id(e) in copies:
            return copies[id(e)]
        outside = e["op"] in ("state", "input") or (
            e["op"] == "var" and e["name"] != own and not e["name"].startswith(own + "."))
        if outside:
            key = e["op"], e.get("field") or e.get("name")
            if key not in known:
                known[key] = f"capture{len(params) + 1}"
                params.append(dict(name=known[key], type=e["type"]))
                args.append(e)
            out = var(known[key], e["type"], e["at"])
        else:
            out = dict(e)
            if "args" in e:
                out["args"] = [walk(a) for a in e["args"]]
            if "arg" in e:
                out["arg"] = walk(e["arg"])
        copies[id(e)] = out
        return out
    return walk(body), params, args


def find(x, env):
    at = x.at
    if len(x.items) != 3 or type(x.items[1]) is not Vec or len(x.items[1].items) != 2:
        fail(at, "find takes [name queue] and a condition")
    name, source = x.items[1].items
    sym_name(name, at, "find name")
    q = queue_arg(source, env, at, "find")
    depth, of = env.get("depth", 0) + 1, q["type"]["of"]
    own = f"item{depth}"
    item = (struct({f["name"]: var(f"{own}.{f['name']}", f["type"], at) for f in of["fields"]}, of, at)
            if of["kind"] == "record" else var(own, of, at))
    name = binder(name, at, "find name", "find")
    inner = dict(env, depth=depth, lets={**env["lets"], name: item}, consts={**env["consts"], name: None})
    body, params, args = capture(expect(elab(x.items[2], inner), BOOL, at, "find condition"), own)
    return dict(node("find", [q, *args], INT, at), params=params, item=own, body=body)


# ----- The expression dispatcher

def connective(op, x, env):
    """and/or whose operands may be static or a for."""
    neutral, args, special, at = op == "and", [], False, x.at
    decided = lit(not neutral, at)
    for form in x.items[1:]:
        v, touched = static(form, env)
        if touched and v is not None:
            special = True
            if type(v) is not bool:
                fail(at, f"{op} expects bool, got int")
            if v != neutral:
                return decided
        elif head(form) == "for":
            special = True
            for item in loop(form, env):
                e = expect(item, BOOL, at, op)
                if e["op"] != "lit":
                    args.append(e)
                elif e["value"] != neutral:
                    return decided
        else:
            args.append(expect(elab(form, env), BOOL, at, op))
    if special and not args:
        return lit(neutral, at)
    return args[0] if special and len(args) == 1 else node(op, args, BOOL, at)


def loop(x, env):
    if len(x.items) != 3:
        fail(x.at, "for takes ranges and one expression")
    return [elab(x.items[2], inner) for inner in ranges(x.items[1], env, x.at)]


def conditional(x, env):
    at, args = x.at, x.items[1:]
    if len(args) < 3 or len(args) % 2 == 0:
        fail(at, "if needs condition/value pairs and a final else")
    conditions, branches = [], []
    for test, value in zip(args[:-1:2], args[1::2]):
        c, touched = static(test, env)
        known = touched and type(c) is bool
        if known and not c:
            continue
        if not known:
            conditions.append(elab(test, env))
        branches.append(elab(value, env))
        if known:
            break
    else:
        branches.append(elab(args[-1], env))
    t = branches[0]["type"]
    for b in branches:
        t = join(t, b["type"])
        if t is None:
            fail(at, "if branches have unrelated types")
    if not conditions:
        return branches[0]
    return branch([expect(c, BOOL, at, "if condition") for c in conditions], branches, t, at, "if branch")


def elab(x, env):
    at = x.at
    if type(x) is Lit:
        if type(x.value) is int and not MIN <= x.value <= MAX:
            fail(at, "only integers are supported")
        return lit(x.value, at)
    if type(x) is Sym:
        return resolve(x, env)
    if type(x) is Vec and not x.items:
        return node("queue", [], EMPTY, at)
    if type(x) is Rec and x.entries:
        items = {k: elab(v, env) for k, v in entries(x, at)}
        return struct(items, {"kind": "record",
                              "fields": [dict(name=k, type=e["type"]) for k, e in items.items()]}, at)
    op = head(x)
    if op is None:
        fail(at, "call head must be a symbol" if type(x) is Call else "this is not an expression")
    args = x.items[1:]
    n = len(args)

    def arity(count, message):
        if n != count:
            fail(at, message)

    v, touched = static(x, env)
    if touched and v is not None:
        return lit(v, at)
    if op in ("and", "or"):
        if n < 2 and not (n == 1 and head(args[0]) == "for"):
            fail(at, f"{op} needs at least two operands")
        return connective(op, x, env)
    if op == "for":
        items = loop(x, env)
        if not items:
            fail(at, "for has no elements")
        t = items[0]["type"]
        for e in items:
            t = join(t, e["type"]) or fail(at, "for elements have unrelated types")
        return vector(items, t, at)
    if op == "at":
        return read_at(x, env)
    if op == "put":
        return write_at(x, env)
    if op == "not":
        arity(1, "not takes one operand")
        return node(op, [expect(elab(args[0], env), BOOL, at, op)], BOOL, at)
    if op in ("=", "not="):
        arity(2, f"{op} takes two operands")
        a, b = elab(args[0], env), elab(args[1], env)
        if composite(a) and composite(b):
            e = same_elements(a, b, at)
            return e if op == "=" else node("not", [e], BOOL, at)
        return comparison(op, a, b, at)
    if op in COMPARE or op in ("+", "-"):
        arity(2, f"{op} takes two operands")
        return node(op, [expect(elab(a, env), INT, at, op) for a in args],
                    BOOL if op in COMPARE else INT, at)
    if op == "if":
        return conditional(x, env)
    if op == "default":
        arity(2, "default takes an option and a value")
        o, d = elab(args[0], env), elab(args[1], env)
        if o["type"]["kind"] != "option":
            fail(at, "default expects an option")
        return node(op, [o, coerce(d, o["type"]["of"], at, op)], o["type"]["of"], at)
    if op == "some?":
        arity(1, "some? takes one operand")
        o = elab(args[0], env)
        if o["type"]["kind"] != "option":
            fail(at, "some? expects an option")
        return node(op, [o], BOOL, at)
    if op == "let":
        arity(2, "let takes bindings and one expression")
        return elab(args[1], bind(args[0], env, at))
    if op in env["helpers"]:
        h = env["helpers"][op]
        given = [elab(a, env) for a in args]
        arity(len(h["params"]), f"{op} takes {len(h['params'])} arguments")
        flat = [s for a, p in zip(given, h["params"]) for s in scalars(fit(a, p["type"], at, op))]
        return dict(node("call", flat, h["type"], at), name=op)
    if op == "*":
        return product(x, env)
    if op in ("min", "max"):
        return extreme(op, x, env)
    if op == "length":
        arity(1, "length takes one queue")
        return node(op, [queue_arg(args[0], env, at, op)], INT, at)
    rest = {"count": tally, "first": first_index, "push": push, "remove": remove, "find": find}
    if op not in rest:
        fail(at, f"operation {op} is not allowed in a machine expression")
    return rest[op](x, env)


# ----- Declarations

def type_form(x, env, at, scalar=False):
    """scalar excludes records, arrays and queues, as in init parameters."""
    if type(x) is Sym:
        name = ".".join(x.parts)
        if name in ("int", "bool", "str"):
            return {"kind": name}
        if scalar or name not in env["records"]:
            fail(at, f"unknown type {name}")
        return env["records"][name]
    if type(x) is Rec and x.entries and not scalar:
        return {"kind": "record", "fields": fields_form(x, env, at, "record")}
    op = head(x)
    if op is None:
        fail(at, "malformed type")
    args = x.items[1:]
    if op in ("enum", "set-of"):
        if not args or not all(type(a) is Lit and type(a.value) is str for a in args):
            fail(at, "enum values must be keywords" if op == "enum" else "set-of needs keywords")
        t = enum(a.value for a in args)
        if op == "enum":
            return t
        if scalar:
            fail(at, "sets are not allowed here")
        return array(len(t["values"]), BOOL, t["values"])
    if op == "option":
        if len(args) != 1:
            fail(at, "option takes one type")
        t = type_form(args[0], env, at, True)
        if t["kind"] == "option":
            fail(at, "nested options are not supported")
        return option(t)
    if op == "array":
        if scalar:
            fail(at, "arrays are not allowed here")
        if len(args) != 2:
            fail(at, "array takes a size and a type")
        keys = type_form(args[0], env, at)["values"] if head(args[0]) == "enum" else None
        size = len(keys) if keys else constant(args[0], env, int, at, "array size")
        if size < 1:
            fail(at, "array size must be positive")
        return array(size, type_form(args[1], env, at), keys)
    if op == "queue":
        if scalar:
            fail(at, "queues are not allowed here")
        if len(args) != 1:
            fail(at, "queue takes one type")
        of = type_form(args[0], env, at)
        parts = [f["type"] for f in of["fields"]] if of["kind"] == "record" else [of]
        if any(t["kind"] in ("array", "record", "queue") for t in parts):
            fail(at, "queue items are scalars or records of scalars")
        if of["kind"] == "option":
            fail(at, "queue items cannot be options")
        return {"kind": "queue", "of": of}
    fail(at, f"unknown type constructor {op}")


def fields_form(x, env, at, what):
    if type(x) is not Rec:
        fail(at, f"{what} must be a table of field types")
    out = []
    for name, form in entries(x, at):
        if name == "type":
            fail(at, "the field name type is reserved for the input tag and the output tag")
        out.append(dict(name=name, type=type_form(form, env, x.at)))
    return out


def typed_params(seq, env, at, scalar=False):
    if type(seq) is not Vec:
        fail(at, "parameters must be a [name type ...] sequence")
    if len(seq.items) % 2:
        fail(at, "parameters come in name/type pairs")
    out = [dict(name=sym_name(n, at, "parameter"), type=type_form(t, env, at, scalar))
           for n, t in zip(seq.items[::2], seq.items[1::2])]
    if len(by_name(out)) != len(out):
        fail(at, "duplicate parameter")
    return out


def record_form(x, env, at, what, declared):
    """Assignments to scalar fields, sorted."""
    if type(x) is not Rec:
        fail(at, f"{what} must be a record literal")
    out = []
    for k, form in entries(x, at):
        if k not in declared:
            if k in env["check_only"] and what[:4] != "emit":
                fail(at, f"{what} sets {k}, which exists only while checking")
            fail(at, f"{what} sets undeclared field {k}")
        value = fit(elab(form, env), declared[k], at, f"field {k}")
        for field, _, path in flatten(k, declared[k]):
            e = value
            for step in path:
                e = e["items"][step]
            # An element copied from itself is an unmentioned field.
            if not (what[:4] != "emit" and path and e["op"] == "state" and e["field"] == field):
                out.append(dict(field=field, value=e))
    return in_order(out, "field")


def conjoin(conditions, at):
    """One guard from conditions in order: nested ands flatten, true vanishes."""
    args = []
    for c in conditions:
        if c["op"] == "and":
            args += c["args"]
        elif not (c["op"] == "lit" and c["value"] is True):
            args.append(c)
    return lit(True, at) if not args else args[0] if len(args) == 1 else node("and", args, BOOL, at)


def negate(e):
    if e["op"] == "not":
        return e["args"][0]
    if e["op"] in OPPOSITE:
        return node(OPPOSITE[e["op"]], e["args"], BOOL, e["at"])
    return node("not", [e], BOOL, e["at"])


def before_emits(x):
    n = len(x.items)
    while head(x.items[n - 1]) in ("emit", "when", "for"):
        n -= 1
    return n


def emits(x, env):
    """The trailing emit forms in order, or None when no output is declared."""
    out = []

    def emission(e, env, conditions):
        at = e.at
        kind = label(e.items[1], env, at, "output kind") if len(e.items) > 1 else None
        declared = (env["outputs"] or {}).get(kind)
        if declared is None:
            fail(at, f"emit uses undeclared output {kind}")
        if len(e.items) > 3:
            fail(at, "emit takes an output kind and a record")
        given = e.items[2] if len(e.items) == 3 else Rec((), at)
        fields = record_form(given, env, at, f"emit {kind}", declared)
        present = {f["field"] for f in fields}
        for f in declared:
            for name, t, _ in flatten(f, declared[f]):
                if name not in present:
                    if t["kind"] != "option":
                        fail(at, f"emit {kind} must set field {name}")
                    fields.append(dict(field=name, value={"op": "none", "type": t, "at": at}))
        entry = dict(kind=kind, fields=in_order(fields, "field"))
        guard = conjoin(conditions, at)
        if guard["op"] != "lit":
            out.append(dict(entry, when=guard))
        elif guard["value"]:
            out.append(entry)

    def visit(e, env, conditions):
        op = head(e)
        if op == "emit":
            emission(e, env, conditions)
        elif op in ("when", "for") and len(e.items) > 2:
            if op == "when":
                test = expect(elab(e.items[1], env), BOOL, e.at, "when")
                scopes, conditions = [env], [*conditions, test]
            else:
                scopes = ranges(e.items[1], env, e.at)
            for inner in scopes:
                for child in e.items[2:]:
                    visit(child, inner, conditions)
        else:
            fail(e.at, "expected an emit form")
    for e in x.items[before_emits(x):]:
        visit(e, env, [])
    return None if env["outputs"] is None else out


def action(name, x, env, at, guard, update):
    out = dict(name=name, input=env["kind"], guard=guard,
               update=record_form(update, env, at, "update", env["assigned"]), at=at)
    emitted = emits(x, env)
    return out if emitted is None else dict(out, emit=emitted)


def decide(x, env, conditions):
    """The actions of a tree. Conditions accumulate from the outside in."""
    op, at = head(x), x.at
    if op == "action":
        n = before_emits(x)
        if n not in (3, 4):
            fail(at, "action inside on takes a name, an optional guard, a record and any emits")
        name = named(x.items[1], env, at, "action name")
        if n == 4:
            conditions = [*conditions, expect(elab(x.items[2], env), BOOL, at, "guard")]
        yield action(name, x, env, at, conjoin(conditions, at), x.items[n - 1])
    elif op in ("let", "for"):
        if len(x.items) < 3:
            fail(at, f"{op} needs a body")
        for inner in [bind(x.items[1], env, at)] if op == "let" else ranges(x.items[1], env, at):
            for child in x.items[2:]:
                yield from decide(child, inner, conditions)
    elif op == "choose":
        pairs = x.items[1:]
        if not pairs or len(pairs) % 2:
            fail(at, "choose needs condition/action pairs")
        for i in range(0, len(pairs), 2):
            test, body = pairs[i:i + 2]
            if type(test) is Lit and test.value == "else":
                if i == 0 or i + 2 < len(pairs):
                    fail(at, ":else must be the last of several choose branches")
                yield from decide(body, env, conditions)
            else:
                c = expect(elab(test, env), BOOL, test.at, "choose condition")
                yield from decide(body, env, [*conditions, c])
                conditions = [*conditions, negate(c)]
    else:
        fail(at, "on accepts only action, choose, let and for")


REPEATABLE = ("input", "output", "action", "on", "invariant", "for")


def machine(name, statements, at, checked=False):
    """The machine to ship or, when checked, the one to check.

    A checking block is always elaborated, into the second. The first is built as
    if the block were absent, so it cannot depend on anything the block declares.
    """
    own = [s for s in statements if head(s) != "checking"]
    blocks = [s for s in statements if head(s) == "checking"]
    for s in blocks[1:]:
        fail(s.at, "duplicate checking block")
    if not blocks:
        return build(name, own, at)
    if len(blocks[0].items) < 2:
        fail(blocks[0].at, "checking needs a statement")
    extra = blocks[0].items[1:]
    check_only = {k for s in extra if head(s) == "state" and len(s.items) > 1 and type(s.items[1]) is Rec
                  for k, _ in s.items[1].entries}
    shipped = build(name, own, at, (), check_only)
    merged = build(name, own, at, extra, check_only)
    return merged if checked else shipped


def build(name, statements, at, extra=(), check_only=frozenset()):
    """One machine from its statements, with those of a checking block in extra."""
    helpers, records, names, lifted = {}, {}, set(), {}
    # What the block adds: fields, events, promises and records of what happened.
    ghost, events, promises, tracks = {}, set(), {}, {}
    out = dict(name=name, state=None, inputs=[], params=[], init=None, helpers=[], actions=[], invariants=[])

    def claim(n, at):
        if n in names:
            fail(at, f"duplicate name {n}")
        names.add(n)

    def lift(key, base, build):
        if key not in lifted:
            k, new = 1, base
            while new in names or new in helpers:
                k += 1
                new = f"{base}-{k}"
            h = build(new)
            claim(new, h["at"])
            helpers[new] = h
            out["helpers"].append(h)
            lifted[key] = new
        return lifted[key]

    scope = dict(vars={}, lets={}, consts={}, helpers=helpers, records=records, lift=lift, outputs=None,
                 check_only=check_only)
    rows = []

    def unroll(s, env, added, inside=False):
        op = head(s)
        if op is None:
            fail(s.at, "expected a machine statement")
        if inside and op not in REPEATABLE and not (added and op in ("assume", "track")):
            fail(s.at, "for accepts only input, output, action, on, invariant and for"
                 + (", and assume and track while checking" if added else ""))
        if op != "for":
            rows.append((op, s, env, added))
            return
        if len(s.items) < 3:
            fail(s.at, "for needs a body")
        for inner in ranges(s.items[1], env, s.at):
            for child in s.items[2:]:
                unroll(child, inner, added, True)

    # The block comes last, so the machine's own statements also come first below.
    for added, s in [*((False, s) for s in statements), *((True, s) for s in extra)]:
        if head(s) != "const":
            unroll(s, scope, added)
            continue
        if len(s.items) != 3:
            fail(s.at, "const takes a name and a constant int or bool")
        cname = binder(s.items[1], s.at, "constant name", "const")
        v, _ = static(s.items[2], scope)
        if v is None:
            fail(s.at, "const takes a name and a constant int or bool")
        if cname in scope["consts"]:
            fail(s.at, f"duplicate constant {cname}")
        scope = dict(scope, consts={**scope["consts"], cname: v})

    def parts(s, low, high, message):
        if not low <= len(s.items) - 1 <= high:
            fail(s.at, message)
        return s.items[1:]

    for op, s, env, _ in rows:
        if op == "record":
            rname, form = parts(s, 2, 2, "record takes a name and a table of field types")
            rname = sym_name(rname, s.at, "record name")
            if rname in records or rname in ("int", "bool", "str"):
                fail(s.at, f"duplicate type {rname}")
            records[rname] = {"kind": "record", "fields": fields_form(form, env, s.at, "record")}
    declared = {"input": {}, "output": {}}
    state = recorded = None
    for op, s, env, added in rows:
        if op == "state" and added:
            if recorded is not None:
                fail(s.at, "duplicate state declaration while checking")
            recorded = fields_form(*parts(s, 1, 1, "state takes a table of field types"), env, s.at, "state")
            ghost = by_name(recorded)
        elif op == "output" and added:
            fail(s.at, "a checking block declares no outputs")
        elif op == "state":
            if state is not None:
                fail(s.at, "duplicate state declaration")
            fields = fields_form(*parts(s, 1, 1, "state takes a table of field types"), env, s.at, "state")
            state = by_name(fields)
            stored = fields
        elif op in declared:
            kind, *rest = parts(s, 1, 2, f"{op} takes a kind and a table of field types")
            kind = label(kind, env, s.at, f"{op} kind")
            if kind in declared[op]:
                fail(s.at, f"duplicate {op} {kind}")
            fields = fields_form(rest[0], env, s.at, op) if rest else []
            flat = in_order(flat_fields(fields, s.at, f"{op} field"))
            if op == "input":
                for f in flat:
                    if f["type"]["kind"] == "queue":
                        fail(s.at, f"input field {f['name']} is a queue; send one item at a time")
            declared[op][kind] = by_name(fields)
            if added:
                events.add(kind)
            out.setdefault(op + "s", []).append(dict(kind=kind, fields=flat))
    if state is None:
        fail(at, "missing state declaration")
    for f in recorded or []:
        if f["name"] in state:
            fail(at, f"state field {f['name']} is declared both by the machine and while checking")
    own = {**state}
    state = {**state, **ghost}
    out["state"] = in_order(flat_fields([*stored, *(recorded or [])], at, "state field"))
    for what in ("input", "output"):
        shared = {}
        for v in out.get(what + "s", []):
            for f in v["fields"]:
                if not same(shared.setdefault(f["name"], f["type"]), f["type"]):
                    fail(at, f"{what} field {f['name']} has different types in different {what}s")
        if what + "s" in out:
            out[what + "s"] = in_order(out[what + "s"], "kind")

    def without(env, params):
        """env with parameters in scope, which hide constants of that name."""
        return dict(env, vars=by_name(params), consts={**env["consts"], **{p["name"]: None for p in params}})

    def action_env(form, who, s, env, added=None):
        kind = label(form, env, s.at, "input kind")
        if kind not in declared["input"]:
            fail(s.at, f"{who} uses undeclared input {kind}")
        if added == "action" and kind not in events:
            fail(s.at, f"{who} may not handle {kind}, an input of the machine; use assume or track")
        if added == "rule" and kind in events:
            fail(s.at, f"{who} needs an input of the machine, not {kind}")
        return dict(env, state=state, assigned=ghost if added else state,
                    input=declared["input"][kind], kind=kind,
                    outputs=None if added or "outputs" not in out else declared["output"])

    def add(a):
        claim(a["name"], a["at"])
        if "outputs" in out:
            a.setdefault("emit", [])
        out["actions"].append(a)

    def helper_body(env, params):
        env = without(env, params)
        env.pop("state", None)
        return env

    def complete(fields, declared, at):
        """Check that init sets every field of its part of the machine."""
        given = {f["field"] for f in fields}
        for f in in_order(flat_fields([dict(name=k, type=t) for k, t in declared.items()], at, "state field")):
            if f["name"] not in given and f["type"]["kind"] != "option":
                fail(at, f"init must set field {f['name']}")

    for op, s, env, _ in rows:
        if op == "defn":
            hname, params, body = parts(s, 3, 3, "defn takes a name, parameters and one expression")
            hname = sym_name(hname, s.at, "helper name")
            params = typed_params(params, env, s.at)
            body = elab(body, helper_body(env, params))
            claim(hname, s.at)
            if composite(body):
                fail(s.at, "a helper returns one scalar value")
            if body["type"]["kind"] == "empty":
                fail(s.at, "a helper cannot return an untyped empty queue")
            helpers[hname] = dict(params=params, type=body["type"])
            out["helpers"].append(dict(name=hname, params=flat_fields(params, s.at, "helper parameter"),
                                       body=body, type=body["type"], at=s.at))
    started = False
    for op, s, env, added in rows:
        if op in ("state", "input", "output", "record", "defn"):
            continue
        if op == "init":
            if started if added else out["init"]:
                fail(s.at, "duplicate init")
            if added and not out["init"]:
                fail(at, "missing init")
            # A checking block starts its own fields from the machine's
            # parameters, so its init repeats no parameter list.
            seq, *requires, fields = ([None, *parts(s, 1, len(s.items), "init takes a record")] if added else
                                      parts(s, 2, len(s.items), "init takes parameters and a record"))
            params = out["params"] if added else typed_params(seq, env, s.at, True)
            env = without(env, params)
            for r in requires:
                if head(r) != "requires" or len(r.items) != 2:
                    fail(r.at, "init expects (requires expr) forms before its record")
            requires = [expect(elab(r.items[1], env), BOOL, s.at, "requires") for r in requires]
            fields = record_form(fields, env, s.at, "init", ghost if added else state)
            complete(fields, ghost if added else own, s.at)
            if added:
                started = True
                out["init"]["requires"] += requires
                out["init"]["fields"] = in_order([*out["init"]["fields"], *fields], "field")
            else:
                out["params"] = params
                out["init"] = dict(requires=requires, fields=fields, at=s.at)
        elif op == "assume" and added:
            kind, test = parts(s, 2, 2, "assume takes an input kind and a condition")
            env = action_env(kind, "assume", s, env, "rule")
            promises.setdefault(env["kind"], []).append(expect(elab(test, env), BOOL, s.at, "assume"))
        elif op == "track" and added:
            kind, fields = parts(s, 2, 2, "track takes an input kind and a record")
            env = action_env(kind, "track", s, env, "rule")
            if env["kind"] in tracks:
                fail(s.at, f"duplicate track {env['kind']}")
            tracks[env["kind"]] = record_form(fields, env, s.at, "track", ghost)
        elif op == "action":
            if before_emits(s) != 5:
                fail(s.at, "action takes a name, an input kind, a guard, a record and any emits")
            aname = named(s.items[1], env, s.at, "action name")
            env = action_env(s.items[2], f"action {aname}", s, env, added and "action")
            guard = expect(elab(s.items[3], env), BOOL, s.at, "guard")
            add(action(aname, s, env, s.at, guard, s.items[4]))
        elif op == "on":
            if len(s.items) < 4:
                fail(s.at, "on takes an input kind, a condition and actions")
            env = action_env(s.items[1], "on", s, env, added and "action")
            condition = expect(elab(s.items[2], env), BOOL, s.at, "on condition")
            for child in s.items[3:]:
                for a in decide(child, env, [condition]):
                    add(a)
        elif op == "invariant":
            iname, body = parts(s, 2, 2, "invariant takes a name and one expression")
            iname = named(iname, env, s.at, "invariant name")
            body = expect(elab(body, dict(env, state=state)), BOOL, s.at, "invariant")
            claim(iname, s.at)
            out["invariants"].append(dict(name=iname, expr=body, at=s.at))
        else:
            fail(s.at, f"unknown machine statement {op}")
    if not out["init"]:
        fail(at, "missing init")
    if ghost and not started:
        complete([], ghost, at)
    # A caller keeps its promises, and the record follows every accepted call.
    for a in out["actions"]:
        if a["input"] in promises:
            a["guard"] = conjoin([conjoin(promises[a["input"]], at), a["guard"]], a["at"])
        a["update"] = in_order([*a["update"], *tracks.get(a["input"], [])], "field")
    if not out["actions"]:
        fail(at, "a machine needs an action")
    return out

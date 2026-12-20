"""Elaborate unexpanded Hy data. No expansion or evaluation of source forms."""
import hy
from hy.models import Dict, Expression, Integer, Keyword, List, String, Symbol

from .codec import raw, require
from .schema import OPERATORS, normalize, typ


def symbol(x):
    require(type(x) is Symbol, f"expected symbol, got {x}")
    return str(x)


def key(x):
    require(type(x) in (Keyword, String), f"expected keyword, got {x}")
    return x.name if type(x) is Keyword else str(x)


def pairs(xs, cls):
    require(type(xs) is cls and len(xs) % 2 == 0, "expected name/value pairs")
    return zip(xs[::2], xs[1::2])


def declaration(t):
    if type(t) is Symbol:
        return typ({"kind": str(t)})
    require(type(t) is Expression and t, "invalid type")
    if symbol(t[0]) == "option" and len(t) == 2:
        return typ(dict(kind="option", of=declaration(t[1])))
    require(symbol(t[0]) == "enum", "invalid type constructor")
    return typ(dict(kind="enum", values=sorted(set(map(key, t[1:])), key=raw)))


def fields(xs):
    return sorted([dict(name=key(k), type=declaration(v)) for k, v in pairs(xs, Dict)],
                  key=lambda f: raw(f["name"]))


def params(xs):
    return [dict(name=symbol(k), type=declaration(v)) for k, v in pairs(xs, List)]


def elaborate(form, filename="<hy>"):
    def at(x):
        return f"{filename}:{x.start_line}"

    def expr(x):
        loc = at(x)
        if type(x) in (Keyword, String, Integer):
            return dict(op="lit", at=loc, value=int(x) if type(x) is Integer else key(x))
        if type(x) is Symbol:
            if str(x) in ("True", "False"):
                return dict(op="lit", at=loc, value=str(x) == "True")
            if str(x) == "None":
                return dict(op="none", at=loc)
            return dict(op="var", at=loc, name=str(x))
        require(type(x) is Expression and x, f"{loc} unsupported expression")
        op = symbol(x[0])
        if op == ".":
            require(len(x) == 3 and symbol(x[1]) in ("state", "input"),
                    f"{loc} unsupported access")
            return dict(op=str(x[1]), at=loc, field=symbol(x[2]))
        args = [expr(y) for y in x[1:]]
        if op in OPERATORS:
            return dict(op=op, at=loc, args=args)
        return dict(op="call", name=op, at=loc, args=args)

    def updates(xs):
        return sorted([dict(field=key(k), value=expr(v)) for k, v in pairs(xs, Dict)],
                      key=lambda f: raw(f["field"]))

    require(type(form) is Expression and len(form) >= 3 and symbol(form[0]) == "defmachine",
            "expected one defmachine declaration")
    m = dict(name=symbol(form[1]), inputs=[], actions=[], helpers=[], invariants=[])
    for s in form[2:]:
        require(type(s) is Expression and s, "expected machine statement")
        op, loc = symbol(s[0]), at(s)
        if op == "state" and len(s) == 2 and "state" not in m:
            m["state"] = fields(s[1])
        elif op == "input" and len(s) in (2, 3):
            m["inputs"].append(dict(kind=key(s[1]), fields=fields(s[2]) if len(s) == 3 else []))
        elif op == "init" and len(s) >= 3 and "init" not in m:
            m["params"] = params(s[1])
            requires = []
            for r in s[2:-1]:
                require(type(r) is Expression and len(r) == 2 and symbol(r[0]) == "requires",
                        f"{loc} invalid requirement")
                requires.append(expr(r[1]))
            m["init"] = dict(at=loc, requires=requires, fields=updates(s[-1]))
        elif op == "defn" and len(s) == 4:
            m["helpers"].append(dict(name=symbol(s[1]), params=params(s[2]), body=expr(s[3]), at=loc))
        elif op == "action" and len(s) == 5:
            m["actions"].append(dict(name=symbol(s[1]), input=key(s[2]), guard=expr(s[3]),
                                     update=updates(s[4]), at=loc))
        elif op == "invariant" and len(s) == 3:
            m["invariants"].append(dict(name=symbol(s[1]), expr=expr(s[2]), at=loc))
        else:
            raise ValueError(f"{loc} invalid or duplicate declaration {op}")
    m["inputs"].sort(key=lambda i: raw(i["kind"]))
    return normalize(m)


def parse(text, filename="<hy>"):
    forms = list(hy.read_many(text, filename=filename))
    require(len(forms) == 1, f"{filename} needs one declaration")
    return elaborate(forms[0], filename)

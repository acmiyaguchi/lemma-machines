"""Canonical v1 data. Only data constructors reach the Hy reader."""
import re
from urllib.parse import unquote_to_bytes

import hy
from hy.models import Expression, Integer, String, Symbol

MIN, MAX = -(1 << 63), (1 << 63) - 1


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def raw(s):
    return s.encode("utf8", "surrogateescape")


def encode(value):
    if type(value) is str:
        return '"' + "".join(chr(b) if 32 <= b <= 126 and b not in (34, 37, 92)
                             else f"%{b:02X}" for b in raw(value)) + '"'
    if type(value) is bool:
        return "true" if value else "false"
    if type(value) is int and MIN <= value <= MAX:
        return str(value)
    if type(value) is list:
        return "(seq" + "".join(" " + encode(x) for x in value) + ")"
    if type(value) is dict and value and all(type(k) is str for k in value):
        entries = (f" ({encode(k)} {encode(value[k])})" for k in sorted(value, key=raw))
        return "(record" + "".join(entries) + ")"
    raise ValueError(f"unsupported v1 value {value!r}")


def decode(x):
    if type(x) is String:
        return unquote_to_bytes(str(x)).decode("utf8", "surrogateescape")
    if type(x) is Integer:
        return int(x)
    if type(x) is Symbol and str(x) in ("true", "false"):
        return str(x) == "true"
    require(type(x) is Expression and x and type(x[0]) is Symbol, "invalid data form")
    if str(x[0]) == "seq":
        return [decode(v) for v in x[1:]]
    require(str(x[0]) == "record", f"unknown form {x[0]}")
    out = {}
    for pair in x[1:]:
        require(type(pair) is Expression and len(pair) == 2 and type(pair[0]) is String,
                "invalid record entry")
        key = decode(pair[0])
        require(key not in out, f"duplicate key {key}")
        out[key] = decode(pair[1])
    return out


def strip_locations(x):
    if type(x) is dict:
        return {k: strip_locations(v) for k, v in x.items() if k != "at"}
    if type(x) is list:
        return list(map(strip_locations, x))
    return x


def validate(kind, data, machine):
    if kind == "ir":
        from .schema import normalize
        require(encode(normalize(data)) == encode(data), "invalid types or non-normal IR")
    elif kind == "trace":
        from .schema import check_trace
        check_trace(data, machine)
    else:
        raise ValueError(f"unsupported document kind {kind}")


def write(kind, data, machine=None):
    validate(kind, data, machine)
    return f"(lemma-{kind} 1 {encode(data)})"


# No reader macros, interpolation, escapes, comments or extra forms.
TOKEN = re.compile(r'"[ !#-\[\]-~]*"|[() ]|[a-z0-9-]+')


def read(kind, text, machine=None):
    pos = 0
    while pos < len(text):
        match = TOKEN.match(text, pos)
        require(match, f"illegal wire token at {pos}")
        pos = match.end()
    forms = list(hy.read_many(text))
    require(len(forms) == 1, "expected one document")
    form = forms[0]
    require(type(form) is Expression and len(form) == 3 and
            form[0] == Symbol("lemma-" + kind) and type(form[1]) is Integer,
            "unsupported envelope")
    # Version 2 adds outputs, which only the Fennel host runs so far.
    require(int(form[1]) == 1, f"unsupported version {int(form[1])}")
    data = decode(form[2])
    require(text == write(kind, data, machine), "noncanonical v1 document")
    return data

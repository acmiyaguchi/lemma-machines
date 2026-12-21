"""Canonical data, versions 1 to 3, read without evaluating it."""
import re
from urllib.parse import unquote_to_bytes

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
    raise ValueError(f"unsupported value {value!r}")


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
    from .schema import version
    validate(kind, data, machine)
    return f"(lemma-{kind} {version(kind, data)} {encode(data)})"


# The whole grammar: strings, parentheses, integers and a few words. Anything
# else, including comments and escapes, has no token.
TOKEN = re.compile(r'"([ !#-\[\]-~]*)"|([()])| |(-?[0-9]+)(?![a-z0-9-])|([a-z-]+)(?![0-9])')


def forms(text):
    """Nested lists of strings, integers and words, without evaluating anything."""
    top, stack, pos = [], [], 0
    current = top
    while pos < len(text):
        match = TOKEN.match(text, pos)
        require(match, f"illegal wire token at {pos}")
        pos = match.end()
        string, paren, integer, word = match.groups()
        if paren == "(":
            stack.append(current)
            current = []
        elif paren:
            require(stack, "unbalanced document")
            stack[-1].append(current)
            current = stack.pop()
        elif string is not None:
            current.append(unquote_to_bytes(string).decode("utf8", "surrogateescape"))
        elif integer:
            current.append(int(integer))
        elif word:
            current.append(Word(word))
    require(not stack, "unbalanced document")
    return top


class Word:
    def __init__(self, text):
        self.text = text


def word(x):
    return x.text if type(x) is Word else None


def decode(x):
    if type(x) in (str, int):
        return x
    if word(x) in ("true", "false"):
        return word(x) == "true"
    require(type(x) is list and x, "invalid data form")
    if word(x[0]) == "seq":
        return [decode(v) for v in x[1:]]
    require(word(x[0]) == "record", "unknown data form")
    out = {}
    for pair in x[1:]:
        require(type(pair) is list and len(pair) == 2 and type(pair[0]) is str, "invalid record entry")
        require(pair[0] not in out, f"duplicate key {pair[0]}")
        out[pair[0]] = decode(pair[1])
    return out


def read(kind, text, machine=None):
    found = forms(text)
    require(len(found) == 1, "expected one document")
    form = found[0]
    require(type(form) is list and len(form) == 3 and word(form[0]) == "lemma-" + kind
            and type(form[1]) is int, "unsupported envelope")
    # Outputs need version 2 and queues version 3, so each document has one.
    require(form[1] in (1, 2, 3), f"unsupported version {form[1]}")
    data = decode(form[2])
    require(text == write(kind, data, machine), "noncanonical document")
    return data

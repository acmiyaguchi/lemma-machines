"""Host-neutral surface forms. Each frontend produces these and nothing else."""
from collections import namedtuple

from .codec import require

Lit = namedtuple("Lit", "value at")      # an integer, boolean or string
Sym = namedtuple("Sym", "parts at")      # state.head.seq is ("state", "head", "seq")
Call = namedtuple("Call", "items at")    # an operation, type or statement
Vec = namedtuple("Vec", "items at")      # bindings, ranges, parameters, or [] for a queue
Rec = namedtuple("Rec", "entries at")    # (key, form) pairs in source order
Text = namedtuple("Text", "items at")    # a name assembled from literal and constant parts


def head(x):
    """The operation a call names, or None."""
    if type(x) is Call and x.items and type(x.items[0]) is Sym:
        return ".".join(x.items[0].parts)
    return None


def call(op, *items, at):
    return Call((Sym((op,), at), *items), at)


def load(x):
    """Rebuild forms from the JSON written by the TypeScript reader."""
    kind, at = x["k"], x["at"]
    if kind == "lit":
        return Lit(x["value"], at)
    if kind == "sym":
        return Sym(tuple(x["parts"]), at)
    if kind == "rec":
        return Rec(tuple((k, load(v)) for k, v in x["entries"]), at)
    make = {"call": Call, "vec": Vec, "text": Text}.get(kind)
    require(make, f"unknown form {kind}")
    return make(tuple(map(load, x["items"])), at)

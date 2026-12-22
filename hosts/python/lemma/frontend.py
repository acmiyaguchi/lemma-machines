"""Read unexpanded Hy data as surface forms. Nothing in the source is evaluated."""
import hy
from hy.models import Dict, Expression, Float, Integer, Keyword, List, String, Symbol

from . import elaborate as language
from .codec import require
from .forms import Call, Lit, Rec, Sym, Vec, head
from .schema import normalize

CONSTANTS = {"True": True, "False": False}


def key(x):
    require(type(x) in (Keyword, String), f"expected keyword, got {x}")
    return x.name if type(x) is Keyword else str(x)


def reader(filename):
    def read(x, outer=1):
        line = getattr(x, "start_line", None) or outer
        at = f"{filename}:{line}"
        if type(x) in (Keyword, String):
            return Lit(key(x), at)
        if type(x) is Integer:
            return Lit(int(x), at)
        if type(x) is Symbol:
            if str(x) in CONSTANTS:
                return Lit(CONSTANTS[str(x)], at)
            require(str(x) != "nil", f"{at}: use None for an absent option")
            return Sym(("nil",) if str(x) == "None" else (str(x),), at)
        if type(x) is Expression and x and x[0] == Symbol("."):
            require(len(x) > 2 and all(type(p) is Symbol for p in x[1:]), f"{at}: unsupported access")
            return Sym(tuple(map(str, x[1:])), at)
        if type(x) is Dict:
            require(len(x) % 2 == 0, f"{at}: expected name/value pairs")
            return Rec(tuple((key(k), read(v, line)) for k, v in zip(x[::2], x[1::2])), at)
        require(type(x) is not Float, f"{at}: only integers are supported")
        require(type(x) in (Expression, List), f"{at}: unsupported form {x}")
        return (Call if type(x) is Expression else Vec)(tuple(read(y, line) for y in x), at)
    return read


def elaborate(form, filename="<hy>", checked=False):
    form = reader(filename)(form)
    require(head(form) == "defmachine" and len(form.items) > 2, "expected one defmachine declaration")
    name = language.sym_name(form.items[1], form.at, "machine name")
    return normalize(language.machine(name, form.items[2:], form.at, checked))


def parse(text, filename="<hy>", checked=False):
    """The machine to ship or, when checked, that machine with its checking block."""
    forms = list(hy.read_many(text, filename=filename))
    require(len(forms) == 1, f"{filename} needs one declaration")
    return elaborate(forms[0], filename, checked)

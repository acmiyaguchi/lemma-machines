"""Compare observations and report the first distinguishing query."""
from lemma import codec
from lemma.runtime import compare


def query(e):
    return {k: e[k] for k in ("pre", "input", "args", "init") if k in e}


def first_difference(machine, expected, actual):
    for key in ("init", "pre", "input", "args", "enabled", "action", "failure", "post", "outputs"):
        if key not in expected and key not in actual:
            continue
        if key not in expected or key not in actual:
            return key
        if codec.encode(expected[key]) == codec.encode(actual[key]):
            continue
        if key in ("pre", "post"):
            for field, a, b in zip(machine["state"], expected[key], actual[key]):
                if codec.encode(a) != codec.encode(b):
                    return key + "." + field["name"]
        return key
    return None


def check(machine, expected, actual, label, command):
    """Reconstruct the first discovery path when the events came from BFS."""
    try:
        compare(expected, actual, label, command)
    except AssertionError as error:
        paths = {}
        for i, (e, a) in enumerate(zip(expected["events"], actual["events"]), 1):
            prefix = [] if "init" in e else paths.get(codec.encode(e["pre"]))
            field = first_difference(machine, e, a)
            if field:
                start = f"prefix {prefix}" if prefix is not None else f"pre {e['pre']}"
                call = {k: v for k, v in query(e).items() if k != "pre"}
                raise AssertionError(f"{label} event {i}: first difference at {field}\n"
                                     f"{start}, query {call}\n{error}") from error
            if prefix is not None and "post" in e:
                call = {k: v for k, v in query(e).items() if k != "pre"}
                paths.setdefault(codec.encode(e["post"]), [*prefix, call])
        raise

"""Handwritten typed trees and rejection classes for the paired declarations."""

from lemma import codec
from lemma.frontend import parse


def expected_clear():
    boolean = dict(kind="bool")
    integer = dict(kind="int")
    flag = dict(kind="option", of=boolean)

    def action(name):
        return dict(name=name, input="clear", guard=dict(op="lit", type=boolean, value=True),
                    update=[dict(field="flag", value=dict(op="none", type=flag))])

    return dict(name="clear",
                state=[dict(name="count", type=integer), dict(name="flag", type=flag)],
                inputs=[dict(kind="clear", fields=[])], params=[], helpers=[], invariants=[],
                init=dict(requires=[], fields=[
                    dict(field="count", value=dict(op="lit", type=integer, value=0))]),
                actions=[action("preferred"), action("fallback")])


def matches(machine):
    # Python equality alone conflates false with zero.
    return codec.encode(codec.strip_locations(machine)) == codec.encode(expected_clear())


def check_clear(machines):
    for origin, _, machine in machines:
        codec.require(matches(machine), f"{origin} clear tree differs from handwritten IR")
    wrong = expected_clear()
    wrong["init"]["fields"][0]["value"]["type"] = dict(kind="bool")
    codec.require(not matches(wrong), "wrong literal type escaped detection")
    reordered = expected_clear()
    reordered["actions"].reverse()
    codec.require(not matches(reordered), "reversed actions escaped detection")


def check_joins(machines):
    boolean = dict(kind="bool")
    optional = dict(kind="option", of=boolean)
    keep = dict(op="input", field="keep", type=boolean)
    expected = dict(
        flag=dict(op="if", type=optional, args=[
            keep, dict(op="some", type=optional, arg=dict(op="lit", type=boolean, value=False)),
            dict(op="none", type=optional)]),
        text=dict(op="if", type=dict(kind="enum", values=["no", "yes"]), args=[
            keep, dict(op="lit", type=dict(kind="strlit", value="yes"), value="yes"),
            dict(op="lit", type=dict(kind="strlit", value="no"), value="no")]))
    for origin, _, machine in machines:
        action = next(a for a in machine["actions"] if a["name"] == "classify")
        values = {u["field"]: codec.strip_locations(u["value"]) for u in action["update"]}
        for field, expr in expected.items():
            codec.require(codec.encode(values[field]) == codec.encode(expr),
                          f"{origin} wrong join for {field}: {values[field]}")


# Each row names a failure class, a single source edit per host, and the
# diagnostic fragments required from the Fennel and Hy implementations.
REJECTIONS = {
    "clear": [
        ("unknown target", (":flag nil", ":missing nil"), (":flag None", ":missing None"),
         "undeclared field missing", "undeclared field missing"),
        ("integer range", (":count 0", ":count 9223372036854775808"),
         (":count 0", ":count 9223372036854775808"),
         "only integers are supported", "unsupported v1 value 9223372036854775808"),
    ],
    "counter": [
        ("enum membership", ("(= state.mode :counting)", "(= state.mode :paused)"),
         ("(= state.mode :counting)", "(= state.mode :paused)"),
         '"paused" is not one of', "literal outside enum"),
        ("initializer scope", ("(> limit 0)", "(> state.limit 0)"),
         ("(> limit 0)", "(> state.limit 0)"), "state is not available here", "unbound state limit"),
    ],
    "probe": [
        ("unrelated branches", ("input.keep false nil", "input.keep false 1"),
         ("input.keep False None", "input.keep False 1"), "if branches have unrelated types", "unrelated"),
        ("wrong input variant", ("input.keep :yes", "input.v :yes"),
         ("input.keep :yes", "input.v :yes"), "input classify has no field v", "unbound input v"),
        ("strict predicate", ("(not state.ready)", "(not state.a)"),
         ("(not state.ready)", "(not state.a)"), "not expects bool", "not needs booleans"),
        ("helper scope", ("(defn one [] 1)", "(defn one [] state.a)"),
         ("(defn one [] 1)", "(defn one [] state.a)"), "state is not available here", "unbound state a"),
    ],
}


def rejections(work, case, export, fennel_source, hy_source):
    def edit(path, change):
        before, after = change
        text = path.read_text()
        codec.require(before in text, f"missing rejection edit {before} in {path}")
        return text.replace(before, after, 1)

    for label, fnl, hy, f_error, h_error in REJECTIONS.get(case, []):
        bad = work / f"bad-{case}.fnl"
        bad.write_text(edit(fennel_source, fnl))
        result = export(work, bad)
        codec.require(result.returncode and not result.stdout and f_error in result.stderr,
                      f"Fennel {label}: {result.stderr}")
        try:
            codec.write("ir", parse(edit(hy_source, hy), str(hy_source)))
        except ValueError as exc:
            codec.require(h_error in str(exc), f"Hy {label}: {exc}")
        else:
            raise AssertionError(f"Hy accepted {label}")
        print(f"{case} Fennel and Hy reject {label}")

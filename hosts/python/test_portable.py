"""Independent positive and negative controls for portable v1."""
from copy import deepcopy
from pathlib import Path
import unittest
from unittest.mock import patch

import hy

import cases
import observations
from lemma.backend import Failure, Machine
from lemma.codec import MIN, MAX, encode, read, strip_locations, write
from lemma.frontend import parse
from lemma.runtime import compare, replay


def load(case):
    source = cases.source(case, "hy")
    return parse(source.read_text(), str(source))


class CodecTests(unittest.TestCase):
    def test_round_trip(self):
        m = load("probe")
        m["actions"][0]["at"] = "a\0%2F\"é\\\n\udcff"
        text = write("ir", m)
        self.assertIn("a%00%252F%22%C3%A9%5C%0A%FF", text)
        self.assertEqual(read("ir", text), m)
        stripped = write("ir", strip_locations(m))
        self.assertNotIn('"at"', stripped)
        self.assertEqual(read("ir", stripped), strip_locations(m))
        self.assertEqual(encode([MIN, False, MAX]), "(seq -9223372036854775808 false 9223372036854775807)")
        for v in (MAX + 1, MIN - 1, 1.0, None, {}):
            with self.assertRaises(ValueError):
                encode(v)

    def test_canonical_and_data_only(self):
        trace = (cases.ROOT / "ir/fixtures/traces/counter.trace").read_text()
        m = load("counter")
        self.assertEqual(read("trace", trace, m), observations.counter())
        for bad in ((cases.ROOT / "ir/fixtures/traces/invalid.trace").read_text(),
                    trace.replace(" 1 ", " 2 ", 1), trace + " ", trace + trace,
                    trace.replace("(seq 3)", "(seq 03)", 1),
                    trace.replace('("events"', '("events" false) ("events"', 1),
                    '(lemma-trace 1 (print "unexpected"))', '#.(print "unexpected")'):
            with self.subTest(bad=bad[:40]), self.assertRaises(ValueError):
                read("trace", bad, m)

    def test_recheck_wire_types_and_names(self):
        original = load("counter")
        for change in (
            lambda m: m["state"].append(m["state"][0]),
            lambda m: m["inputs"].reverse(),
            lambda m: m["actions"][0].update(input="unknown"),
            lambda m: m["actions"][0]["guard"].update(op="import"),
            lambda m: m["actions"][0]["guard"].update(type={"kind": "int"}),
            lambda m: m["actions"][0]["update"][0].update(field="nope"),
            lambda m: m["helpers"][0]["body"]["args"][0].update(name="unknown"),
        ):
            bad = deepcopy(original)
            change(bad)
            with self.assertRaises(ValueError):
                read("ir", f"(lemma-ir 1 {encode(bad)})")

    def test_each_document_has_one_version(self):
        for case, version in (("probe", 1), ("requests", 2), ("approval", 3)):
            m = load(case)
            for kind, data in (("ir", m), ("trace", getattr(observations, case)())):
                text = write(kind, data, m)
                start = f"(lemma-{kind} {version} "
                self.assertTrue(text.startswith(start), text[:20])
                self.assertEqual(read(kind, text, m), data)
                for other in {1, 2, 3} - {version}:
                    with self.assertRaisesRegex(ValueError, "noncanonical"):
                        read(kind, text.replace(start, f"(lemma-{kind} {other} "), m)
                with self.assertRaisesRegex(ValueError, "unsupported version 4"):
                    read(kind, text.replace(start, f"(lemma-{kind} 4 "), m)

    def test_recheck_queues_and_outputs(self):
        original = load("approval")

        def finds(x):
            if type(x) is dict:
                if x.get("op") == "find":
                    yield x
                x = list(x.values())
            if type(x) is list:
                for y in x:
                    yield from finds(y)
        for change in (
            lambda m: next(finds(m)).update(item="other"),
            lambda m: next(finds(m))["params"].clear(),
            lambda m: next(finds(m))["args"].pop(0),
            lambda m: m["actions"][0]["emit"][0].update(kind="shout"),
            lambda m: m["actions"][0]["emit"][0]["fields"].pop(),
            lambda m: m["actions"][0].pop("emit"),
            lambda m: m["inputs"][0]["fields"].append(dict(name="z", type=m["state"][-1]["type"])),
            lambda m: m["state"][-1]["type"].update(of=dict(kind="queue", of=dict(kind="int"))),
        ):
            bad = deepcopy(original)
            change(bad)
            with self.assertRaises(ValueError):
                write("ir", bad)

    def test_trace_slots(self):
        m = load("probe")
        a = observations.probe()
        text = write("trace", a, m)
        self.assertEqual(read("trace", text, m), a)
        for index, value in [(0, True), (2, [0]), (2, [True, False]), (2, False), (3, 1)]:
            bad = deepcopy(a)
            bad["events"][0]["post"][index] = value
            with self.assertRaises(ValueError):
                write("trace", bad, m)


class FrontendTests(unittest.TestCase):
    def test_no_evaluation(self):
        source = cases.source("probe", "hy").read_text()
        with patch("builtins.print") as sentinel:
            for replacement in ('(print "oops")', "input.missing", "(+ True 1)", "(= True 1)",
                                "(and 0 True)", '(or "" False)', "(later)", "state.a"):
                with self.assertRaises(ValueError):
                    parse(source.replace("(defn one [] 1)", f"(defn one [] {replacement})"))
            sentinel.assert_not_called()
        for bad in (source.replace("state.b", "state.unknown"),
                    source.replace("state.ready", "0"),
                    source.replace("input.v", "input.missing"),
                    source.replace(":a int", ":a (option (option int))"),
                    source + "\n(print 1)"):
            with self.assertRaises(ValueError):
                parse(bad)

    def test_real_hy_macro(self):
        machine = hy.eval(hy.read("""(do (require lemma.macros [defmachine])
          (defmachine tiny (state {:n int}) (input :tick {})
            (init [] {:n 0}) (action plus :tick True {:n (+ state.n 1)})))"""))
        self.assertEqual(machine.step(machine.initial(), {"type": "tick"}), {"n": 1})

    def test_guard_change_survives_stripping(self):
        text = cases.source("counter", "hy").read_text()
        a = strip_locations(parse(text))
        b = strip_locations(parse(text.replace("(< input.by", "(<= input.by")))
        self.assertNotEqual(write("ir", a), write("ir", b))


class RuntimeTests(unittest.TestCase):
    def test_replay(self):
        for case in cases.CASES:
            m = load(case)
            expected = getattr(observations, case)()
            compare(expected, replay(m, expected), case, "make portable")

    def test_reversed_actions_preserve_the_state_but_change_the_decision(self):
        m, expected = load("clear"), observations.clear()
        m["actions"].reverse()
        actual = replay(m, expected)
        event = actual["events"][1]
        self.assertEqual(event["post"], expected["events"][1]["post"])
        self.assertEqual(event["enabled"], ["fallback", "preferred"])
        self.assertEqual(event["action"], "fallback")
        with self.assertRaisesRegex(AssertionError, "clear event 2"):
            compare(expected, actual, "clear", "make portable CASE=clear")

    def test_wrong_dispatch_and_failure_are_detected(self):
        m, expected = load("probe"), observations.probe()
        step = Machine.step_with_action

        def wrong_choice(self, state, event):
            result, action = step(self, state, event)
            return result, "second" if action == "first" else action

        with patch.object(Machine, "step_with_action", wrong_choice):
            with self.assertRaisesRegex(AssertionError, "probe event 2"):
                compare(expected, replay(m, expected), "probe", "make portable")
        wrong = deepcopy(expected)
        wrong["events"][4]["failure"] = "evaluation"
        with self.assertRaisesRegex(AssertionError, "event 5"):
            compare(expected, wrong, "probe", "make portable")

    def test_boundary(self):
        api = Machine(load("probe"))
        for value in (0, "", 1, None):
            with self.assertRaises(Failure) as exc:
                api.step(dict(api.initial(), ready=value), {"type": "choose"})
            self.assertEqual(exc.exception.kind, "malformed")
        for data in ({"type": "choose", "extra": 0}, {"type": "unknown"}, None):
            with self.assertRaises(Failure):
                api.enabled(api.initial(), data)
        with self.assertRaises(Failure):
            api.initial(False)
        for k in (MIN-1, MAX+1, 0.0):
            with self.assertRaises(Failure):
                api.enabled(dict(api.initial(), a=k), {"type": "choose"})

    def test_outputs_and_queues_belong_to_the_caller(self):
        api = Machine(load("approval"))
        first, outputs = api.step(api.initial(), {"type": "request", "tool": "shell"})
        self.assertEqual(outputs, [{"type": "ask", "call-id": 1, "call-tool": "shell"}])
        second, action, _ = api.step_with_action(first, {"type": "request", "tool": "write"})
        self.assertEqual((action, [c["id"] for c in second["waiting"]]), ("hold", [1, 2]))
        self.assertEqual(len(first["waiting"]), 1)
        for _ in range(500):
            second, _ = api.step(second, {"type": "request", "tool": "write"})
        self.assertEqual(second["waiting"][-1]["id"], 502)
        for bad in (None, {}, [None], [{"id": 1}], [{"id": 1, "tool": "read", "more": 0}], [{"id": True, "tool": "read"}]):
            with self.assertRaises(Failure) as exc:
                api.step(dict(first, waiting=bad), {"type": "request", "tool": "read"})
            self.assertEqual(exc.exception.kind, "malformed")

    def test_later_guard_error_is_separate(self):
        src = """(defmachine guards (state {:n int}) (input :go {}) (init [] {:n 0})
                 (action first :go True {}) (action later :go (> (+ state.n 1) 0) {}))"""
        api = Machine(parse(src))
        self.assertEqual(api.step_with_action({"n": MAX}, {"type": "go"}), ({"n": MAX}, "first"))
        with self.assertRaises(Failure) as exc:
            api.enabled({"n": MAX}, {"type": "go"})
        self.assertEqual(exc.exception.kind, "evaluation")
        trace = dict(machine="guards", events=[dict(pre=[MAX], input="go", args=[],
                                                  action="first", post=[MAX])])
        self.assertEqual(read("trace", write("trace", replay(api.ir, trace), api.ir), api.ir), trace)

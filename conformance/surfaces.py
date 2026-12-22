"""Give two separate elaborators the same machines and require the same bytes.

Fennel prints each source in Hy syntax beside its own IR. The Hy frontend must
reach that IR, or reject the source for the same reason.
"""
import argparse
import re
import subprocess

import hy

import conformance
from lemma import codec, elaborate as language
from lemma.frontend import parse

FILES = """
    examples/approval/policy.fnl examples/batch/policy.fnl examples/budget/policy.fnl examples/chord/original.fnl
    examples/chord/corrected.fnl examples/counter/machine.fnl examples/job-runner/machine.fnl
    examples/mailbox/policy.fnl examples/problems/commit.fnl examples/problems/klotski.fnl
    examples/problems/paxos.fnl examples/problems/queens.fnl examples/progress/counter.fnl examples/turn/machine.fnl
    examples/turn-requests/machine.fnl ir/fixtures/clear/machine.fnl ir/fixtures/probe/machine.fnl
    verification/fixtures/batch-system/system.fnl verification/fixtures/check-only/machine.fnl
    verification/fixtures/dispatch/machine.fnl verification/fixtures/heartbeat/machine.fnl
    verification/fixtures/queues/machine.fnl verification/fixtures/token-ring/machine.fnl
    verification/fixtures/cases/invalid.fnl""".split()


def reason(text):
    """A diagnostic without its position or Fennel's spelling of absence."""
    return re.sub(r"^(rejected )?\S+:\d+: ", "", text)


def sources(count, seed, files):
    lines = subprocess.run([conformance.FENNEL, "conformance/surfaces.fnl", str(count), str(seed), *files],
                           cwd=conformance.ROOT, text=True, stdout=subprocess.PIPE, check=True).stdout.split("\n")
    return [lines[i:i + 4] for i in range(0, len(lines) - 1, 4)]


def compare(rows, differences=print):
    """Totals of agreeing and rejected machines, and of differences."""
    agreed = rejected = different = 0
    for name, source, *want in rows:
        try:
            # What ships, then what is checked. They differ when there is a checking block.
            got = [codec.write("ir", codec.strip_locations(parse(source, "m.hy", checked)))
                   for checked in (False, True)]
        except (ValueError, hy.errors.HySyntaxError) as exc:
            got = ["rejected " + str(exc)] * 2
        want, got = "\n".join(want), "\n".join(got)
        if got == want or got.startswith("rejected ") and reason(got.split("\n")[0]) == reason(want.split("\n")[0]):
            agreed += not got.startswith("rejected ")
            rejected += got.startswith("rejected ")
        else:
            different += 1
            differences(f"{name}\n  Fennel {want[:300]}\n  Hy     {got[:300]}")
    return agreed, rejected, different


# Faults planted in the Python elaborator, each of which the comparison must see.
FAULTS = [
    ("conditions = [*conditions, negate(c)]", "pass"),
    ('known[key] = f"capture{len(params) + 1}"', 'known[key] = "capture1"'),
    ('"<" if op == "min" else ">"', '"<"'),
    ("scopes, conditions = [env], [*conditions, test]", "scopes = [env]"),
    ('conjoin([conjoin(promises[a["input"]], at), a["guard"]], a["at"])', 'a["guard"]'),
    ('[*a["update"], *tracks.get(a["input"], [])]', '[*tracks.get(a["input"], []), *a["update"]][:len(a["update"])]'),
    ("shipped = build(name, own, at, (), check_only)", "shipped = build(name, own, at, extra, check_only)"),
    ("if k % 2 else double", "if k % 2 == 0 else double"),
    ('if v != neutral:\n                return decided', 'if False:\n                return decided'),
]


def faults(rows):
    path = conformance.ROOT / "hosts/python/lemma/elaborate.py"
    original = path.read_text()
    for before, after in FAULTS:
        codec.require(original.count(before) == 1, f"fault target not unique: {before}")
        kept = dict(vars(language))
        try:
            exec(compile(original.replace(before, after), str(path), "exec"), vars(language))
            _, _, different = compare(rows, lambda _: None)
        finally:
            vars(language).update(kept)
        codec.require(different, f"no machine noticed the fault {after!r}")
    print(f"{len(FAULTS)} faults in the Python elaborator were all noticed")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--random", type=int, default=150)
    parser.add_argument("--seed", type=int, default=1)
    args = parser.parse_args()
    rows = sources(args.random, args.seed, FILES)
    agreed, rejected, different = compare(rows)
    codec.require(not different, f"{different} machines elaborate differently")
    codec.require(agreed >= len(rows) / 2, "too few machines were accepted to mean much")
    faults(rows)
    print(f"Fennel and Hy agree on {agreed} machines and on {rejected} rejections")


if __name__ == "__main__":
    main()

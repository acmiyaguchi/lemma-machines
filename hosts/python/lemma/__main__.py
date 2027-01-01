"""Command-line entry points for the standalone Hy consumer."""
import argparse
from pathlib import Path
import sys

from .backend import Machine
from .codec import read, write
from .frontend import parse
from .runtime import boards, compare, queens, replay


def main():
    parser = argparse.ArgumentParser()
    commands = parser.add_subparsers(dest="cmd", required=True)
    for cmd in ("export", "emit", "replay", "queens"):
        sub = commands.add_parser(cmd)
        if cmd == "queens":
            sub.add_argument("n", type=int, choices=[4, 8])
            sub.add_argument("--export", action="store_true")
        else:
            sub.add_argument("machine", type=Path)
            if cmd == "export":
                sub.add_argument("--checked", action="store_true", help="include the checking block")
            if cmd == "replay":
                sub.add_argument("trace", type=Path)
    args = parser.parse_args()
    if args.cmd == "queens":
        m = queens(args.n)
        if args.export:
            sys.stdout.write(write("ir", m))
        else:
            count, solutions = boards(m, args.n)
            print(count, "prefixes,", len(solutions), "solutions")
            print(*solutions)
        return
    text = args.machine.read_text()
    if args.cmd == "export":
        sys.stdout.write(write("ir", parse(text, str(args.machine), args.checked)))
        return
    m = read("ir", text)
    if args.cmd == "emit":
        print(Machine(m).source)
    else:
        trace = read("trace", args.trace.read_text(), m)
        result = replay(m, trace)
        compare(trace, result, args.machine, "python -m lemma " + " ".join(sys.argv[1:]))
        sys.stdout.write(write("trace", result, m))


def run():
    try:
        main()
    except (ValueError, OSError, SyntaxError, AssertionError) as error:
        sys.exit(str(error))


if __name__ == "__main__":
    run()

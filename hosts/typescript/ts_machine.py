"""Capture trusted TypeScript, rewrite it to portable data and build a standalone typed Node module."""
import argparse
import json
from pathlib import Path
import subprocess
import sys

from lemma import codec, elaborate, forms, schema

HERE = Path(__file__).resolve().parent
TS = HERE
ROOT = HERE.parent.parent
COUNTER = ROOT / "examples/counter/machine.ts"



def surface(source):
    """The declaration's surface forms as data, checked by the TypeScript compiler."""
    result = subprocess.run(["node", TS / "capture.cjs", source], text=True, capture_output=True)
    if result.returncode:
        codec.require(not result.stdout, "partial TypeScript export")
        raise ValueError(result.stderr.strip())
    return json.loads(result.stdout)


def capture(source, checked=False):
    data = surface(source)
    tree = elaborate.machine(data["name"], [forms.load(s) for s in data["statements"]], data["at"], checked)
    return codec.write("ir", schema.normalize(tree))


def emit(machine):
    # Embed data as a quoted JSON document, never as a JS expression from the source.
    # Use the original integer token even when conversion to Number loses precision.
    data = json.dumps(json.dumps(codec.strip_locations(machine), separators=(",", ":")))
    return (TS / "runtime.cjs").read_text() + (
        f'\nmodule.exports = compile(JSON.parse({data}, (_, v, context) =>\n'
        '  typeof v === "number" ? BigInt(context.source) : v));\n'
    )


def declaration(machine):
    """Emit the public API from the same normalized records used by the runtime."""
    def union(names):
        return " | ".join(map(json.dumps, names))

    def typename(t):
        if t["kind"] == "option":
            return typename(t["of"]) + " | undefined"
        if t["kind"] == "enum":
            return union(t["values"])
        if t["kind"] == "queue":
            return f"readonly ({typename(t['of'])})[]"
        if t["kind"] == "record":
            return record(t["fields"])
        return {"int": "bigint", "str": "string", "bool": "boolean"}[t["kind"]]

    def field(f):
        optional = "?" if f["type"]["kind"] == "option" else ""
        return json.dumps(f["name"]) + optional + ": " + typename(f["type"])

    def record(fields, tag=None):
        parts = [] if tag is None else ["type: " + json.dumps(tag)]
        return "{ " + "; ".join([*parts, *map(field, fields)]) + " }"

    # Only the trailing optional parameters can actually be omitted.
    last = max((i for i, p in enumerate(machine["params"]) if p["type"]["kind"] != "option"), default=-1)
    params = ", ".join(f"arg{i}{'?' if i > last else ''}: {typename(p['type'])}"
                       for i, p in enumerate(machine["params"]))
    variants = "\n  | ".join(record(v["fields"], v["kind"]) for v in machine["inputs"])
    outputs = "".join("\n  | " + record(v["fields"], v["kind"]) for v in machine.get("outputs", []))
    declared = f"export type Output ={outputs};\n" if outputs else ""
    more = ", outputs: Output[]" if outputs else ""
    result = "[state: State" + more + "]" if outputs else "State"
    return f"""export type State = {record(machine["state"])};
export type Input =
  | {variants};
export type Action = {union(a["name"] for a in machine["actions"])};
{declared}export function initial({params}): State;
export function enabled(state: State, input: Input): Action[];
export function stepWithAction(state: State, input: Input): [state: State, action: Action{more}];
export function step(state: State, input: Input): {result};
"""


def build(machine, path):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(emit(machine))
    path.with_suffix(".d.cts").write_text(declaration(machine))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    for name, help_text in [("export", "write canonical IR"), ("emit", "write a CommonJS module"),
                            ("build", "write a CommonJS module and matching declarations")]:
        command = commands.add_parser(name, help=help_text)
        command.add_argument("source", type=Path, nargs="?" if COUNTER.exists() else None, default=COUNTER,
                             help="trusted TypeScript machine declaration")
        if name == "export":
            command.add_argument("--checked", action="store_true", help="include the checking block")
        if name == "build":
            command.add_argument("directory", type=Path)
    args = parser.parse_args()
    try:
        text = capture(args.source, getattr(args, "checked", False))
        machine = codec.read("ir", text)
    except ValueError as exc:
        parser.error(str(exc))
    if args.command == "export":
        sys.stdout.write(text)
    elif args.command == "emit":
        sys.stdout.write(emit(machine))
    else:
        source = args.source.resolve()
        # Bundled declarations are direct children of their case directories.
        # Other machine.ts files retain their source basename.
        bundled = (ROOT / "examples", ROOT / "ir/fixtures")
        basename = (source.parent.name if source.name == "machine.ts" and
                    source.parent.parent in bundled else source.stem)
        build(machine, args.directory / (basename + ".cjs"))


if __name__ == "__main__":
    main()

#!/bin/sh
# Compile outside the checkout and run with just the two CommonJS files.
set -eu
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
node=$(command -v node)
root=$(pwd)
mkdir "$work/build" "$work/run"
(cd hosts/python && PYTHONPATH=.:../typescript:../../conformance uv run --locked python ../typescript/ts_machine.py build ../../examples/turn/machine.ts "$work/build")
# A user declaration named machine.ts retains its own basename, even when
# its parent directory happens to share the name of a bundled example.
mkdir -p "$work/turn" "$work/custom"
cp examples/turn/machine.ts "$work/turn/machine.ts"
(cd "$work/turn" && PYTHONPATH="$root/hosts/python:$root/hosts/typescript:$root/conformance" uv run --project "$root/hosts/python" --locked python "$root/hosts/typescript/ts_machine.py" build machine.ts "$work/custom")
test -f "$work/custom/machine.cjs"
test -f "$work/custom/machine.d.cts"
test ! -e "$work/custom/turn.cjs"
test ! -e "$work/custom/turn.d.cts"
test ! -e "$work/custom/.cjs"
test ! -e "$work/custom/.d.cts"
echo "Standalone machine.ts keeps its basename"
cp hosts/typescript/consumer.cts "$work/build/"
cd "$work/build"
set -- --strict --target es2022 --module node16 --lib es2022 --pretty false
tsc "$@" consumer.cts
cat > invalid.cts <<'EOF'
import { initial, step } from "./turn.cjs";
step(initial(2n), { type: "reply", stop: "stop", "calls?": false });
EOF
if tsc "$@" --noEmit invalid.cts >diagnostic 2>&1; then
  echo "TypeScript accepted a reply without steered?" >&2
  exit 1
fi
grep -F 'error TS2345' diagnostic >/dev/null && grep -F 'steered?' diagnostic >/dev/null || {
  cat diagnostic >&2
  exit 1
}
echo "TypeScript rejected the incomplete reply"
cp turn.cjs consumer.cjs ../run/
cd ../run
env -i "$node" consumer.cjs
echo "Standalone Node consumer passed refusal, steering, termination and malformed input checks"

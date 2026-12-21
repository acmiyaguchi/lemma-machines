#!/bin/sh
# Independent solver checks for the Hy-origin counter plus upstream N=4.
set -eu
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
(cd hosts/python && uv run --locked python -m lemma export ../../examples/counter/machine.hy) > "$work/counter.ir"
(cd hosts/python && PYTHONPATH=.:../../conformance uv run --locked python ../../conformance/run_bridge.py models "$work/counter.ir" "$work")
fennel verification/quint/scripts/check.fnl "$work"
SPEC_VERIFY_JOBS=1 fennel verification/quint/scripts/verify.fnl "$work"
(cd "$work" && tlc -workers 1 -deadlock Machine && tlc -workers 1 -deadlock -config Induction.cfg Machine)
refs=${TLA_EXAMPLES:-"$work/upstream"}
sh examples/reference/fetch.sh "$refs"
sh examples/reference/run.sh "$refs" "$work" Boards
(cd hosts/python && PYTHONPATH=.:../../conformance uv run --locked python ../../conformance/conformance.py queens --reference "$work/Boards.data")

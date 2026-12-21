#!/bin/sh
# Independent solver checks for the Hy-origin counter plus upstream N=4.
set -eu
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
(cd portable && uv run --locked python -m lemma export machines/counter.hy) > "$work/counter.ir"
fennel portable/bridge.fnl models "$work/counter.ir" "$work"
fennel scripts/spec/check.fnl "$work"
SPEC_VERIFY_JOBS=1 fennel scripts/spec/verify.fnl "$work"
(cd "$work" && tlc -workers 1 -deadlock Machine && tlc -workers 1 -deadlock -config Induction.cfg Machine)
refs=${TLA_EXAMPLES:-"$work/upstream"}
sh examples/reference/fetch.sh "$refs"
sh examples/reference/run.sh "$refs" "$work" Boards
(cd portable && uv run --locked python conformance.py queens --reference "$work/Boards.data")

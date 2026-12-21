#!/bin/sh
# Compare projections in a fresh directory. Never write into the reference cache.
set -eu
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
refs=${TLA_EXAMPLES:-"$work/upstream"}
sh examples/reference/fetch.sh "$refs"
sh examples/reference/run.sh "$refs" "$work" Boards Decisions Votes
LEMMA_REF_WORK="$work" fennel examples/run.fnl queens commit klotski paxos
sh examples/reference/run.sh "$refs" "$work" Moves

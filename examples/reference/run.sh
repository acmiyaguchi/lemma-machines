#!/bin/sh
# Isolate TLC metadata and collect numeric observations separately.
set -eu
refs=$1
work=$2
for module in Queens TwoPhase TCommit SlidingPuzzles; do cp "$refs/$module.tla" "$work/"; done
# Only the proof suffix uses Voting/TLAPS. Keep the transition definitions.
sed -e 's/^Ballot ==.*/Ballot == 0..1/' -e 's/^None ==.*/None == -1/' \
    -e '/^V == INSTANCE Voting/,$d' "$refs/Paxos.tla" > "$work/Paxos.tla"
echo '====' >> "$work/Paxos.tla"
cp examples/reference/*.cfg examples/reference/*.tla "$work/"
cd "$work"
shift 2
for name do
  tlc -workers 1 -deadlock -userFile "$name.data" "$name" > "$name.log" 2>&1 ||
    { tail -30 "$name.log"; exit 1; }
  echo "$name"
  grep -E 'distinct states found|Finished in' "$name.log"
done

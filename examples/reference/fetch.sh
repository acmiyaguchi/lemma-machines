#!/bin/sh
# Cache the exact upstream inputs outside the checkout. Verify before use.
set -eu
dir=$1
mkdir -p "$dir"
rev=59fd4c8af32d7e4d6787a5547a8955a0e0aa893e
while read -r digest path; do
  dest="$dir/${path##*/}.tla"
  if [ ! -f "$dest" ]; then
    curl -fsSL "https://raw.githubusercontent.com/tlaplus/examples/$rev/specifications/$path.tla" -o "$dest"
  fi
  if command -v sha256sum >/dev/null; then
    echo "$digest  $dest" | sha256sum -c -
  else
    echo "$digest  $dest" | shasum -a 256 -c -
  fi
done <<'FILES'
ce6c6787ab7e7733c62870f815c2f21460dc9d60747a30689fdc61c891e563bf N-Queens/Queens
e6e72ed0097cca55e80b97af33c3bc54792a504bcbdf639d6d9c666f49c17817 transaction_commit/TwoPhase
98974d8c5ee007f4f62188737c20c7dcdb05af099cc53a59c8b8651331fd925d transaction_commit/TCommit
df0d6a46542a0b1aa7cdb5141923df2ea3770d241e4ca5afde0cb5c2234e76fd SlidingPuzzles/SlidingPuzzles
cda7cef60840dd587f317de41ed25abaaa828f988a51a0b9c502ea6b4e4c0db0 Paxos/Paxos
FILES

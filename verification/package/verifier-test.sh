#!/bin/sh
# Exercise the installed optional verifier against explicit, nonstandard
# filenames. The offline tests need Fennel alone. --models runs real solvers.
set -eu
repo=$(pwd -P)
work=$(mktemp -d "${TMPDIR:-/tmp}/lemma-verifier-test.XXXXXX")
work=$(cd "$work" && pwd -P)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
prefix="$work/stage/opt/lemma tools"
verify="$prefix/bin/lemma-verify"
log="$work/run.log"
fail() { echo "verifier-test: $*" >&2; cat "$log" >&2; exit 1; }
expect() { grep -F "$1" "$log" >/dev/null || fail "missing $1"; }
success() { "$@" >"$log" 2>&1 || fail "command failed: $*"; }
rejected() { if "$@" >"$log" 2>&1; then fail "unexpected success: $*"; fi; }

make -s install-verifier DESTDIR="$work/stage" PREFIX="/opt/lemma tools"
mkdir "$work/application" "$work/scratch"
cp hosts/fennel/package/counter/counter.fnl "$work/application/ticks.fnl"
cp hosts/fennel/package/counter/domain.fnl "$work/application/my bounds.fnl"
cd "$work/application"
case "$PWD/" in "$repo/"*) fail "test must run outside the checkout" ;; esac
unset FENNEL_PATH FENNEL_MACRO_PATH LUA_PATH LUA_PATH_5_4
export TMPDIR="$work/scratch"
export SPEC_PROOF_SAMPLES=20 SPEC_STEPS=3 SPEC_VERIFY_JOBS=1
case "$1" in
  --offline)
    success env QUINT=missing-quint APALACHE=missing-apalache "$verify" \
      --generate-only --out "saved model" ticks.fnl "$PWD/my bounds.fnl"
    expect "simulation: skipped"
    expect "bounded: skipped"
    expect "inductive: skipped"
    for name in model.qnt checks.tsv verify.tsv; do
      [ -s "saved model/$name" ] || fail "no $name"
    done
    grep -F 'inv_bounded' "saved model/model.qnt" >/dev/null || fail "wrong model"
    # Private runners must reject omitted or incomplete generated directories,
    # even when a separate valid directory is also supplied.
    root="$prefix/libexec/lemma-machines"
    fennel_path="$root/?.fnl;$root/hosts/fennel/src/?.fnl"
    for helper in check verify; do
      runner="$root/verification/quint/scripts/$helper.fnl"
      rejected env FENNEL_PATH="$fennel_path" fennel "$runner"
      expect "provide at least one generated model directory"
      rejected env FENNEL_PATH="$fennel_path" fennel "$runner" "saved model" missing
      expect "missing/model.qnt"
      mkdir "$work/incomplete-$helper"
      cp "saved model/model.qnt" "$work/incomplete-$helper/model.qnt"
      rejected env FENNEL_PATH="$fennel_path" fennel "$runner" "$work/incomplete-$helper"
      case "$helper" in check) manifest=checks.tsv ;; verify) manifest=verify.tsv ;; esac
      expect "$work/incomplete-$helper/$manifest"
      : > "$work/incomplete-$helper/$manifest"
      rejected env FENNEL_PATH="$fennel_path" fennel "$runner" "$work/incomplete-$helper"
      expect "no "
    done
    # A deep obligation cannot substitute for an empty required manifest.
    cp "saved model/verify.tsv" "$work/incomplete-verify/verify-deep.tsv"
    rejected env FENNEL_PATH="$fennel_path" SPEC_VERIFY_DEEP=1 fennel \
      "$root/verification/quint/scripts/verify.fnl" "$work/incomplete-verify"
    expect "no obligations in $work/incomplete-verify/verify.tsv"
    "$verify" --generate-only ticks.fnl "my bounds.fnl" >stdout.qnt 2>"$log"
    cmp stdout.qnt "saved model/model.qnt" || fail "generation to stdout differs"
    rejected env QUINT=missing-quint "$verify" ticks.fnl "my bounds.fnl"
    expect "quint not found"
    expect "bounded: skipped"
    for tool in true false; do
      rejected env QUINT="$tool" "$verify" --simulate-only ticks.fnl "my bounds.fnl"
      expect "simulation tool error"
    done
    rejected "$verify" --generate-only ticks.fnl missing-domain.fnl
    expect "missing-domain.fnl"
    echo '{:steps 0}' > invalid.fnl
    rejected "$verify" --generate-only ticks.fnl invalid.fnl
    expect "positive integer :steps"
    # The native checker needs no solver, and finds its policy beside the mapping.
    cp -r "$repo/examples/batch" batch
    cp "$repo/verification/fixtures/batch-system/system.fnl" batch/system.fnl
    sed 's|:policy ".*"|:policy "policy.fnl"|' "$repo/verification/fixtures/batch-system/refine.fnl" > batch/refine.fnl
    sed 's/\[1 2 3\]/[1 2]/g' "$repo/examples/batch/domain.fnl" > batch/domain.fnl
    sed 's/(parameters {:n (range 1 3) :cap (range 1 3)})/(parameters {:n (range 1 2) :cap (range 1 2)})/' \
      "$repo/verification/fixtures/batch-system/verify.fnl" > batch/small.fnl
    checker="$prefix/bin/lemma-check"
    success env QUINT=missing-quint APALACHE=missing-apalache "$checker" batch/system.fnl batch/domain.fnl \
      --properties batch/small.fnl --refines batch/refine.fnl
    expect "10 invariants"
    expect "PASS children-finish/reaching-commit-finishes"
    expect "PASS refines policy.fnl"
    sed 's/(< active state.cap)/(<= active state.cap)/' "$repo/examples/batch/policy.fnl" > batch/policy.fnl
    rejected "$checker" batch/system.fnl batch/domain.fnl --refines batch/refine.fnl
    expect "FAIL refines policy.fnl"
    sed 's/(leads-to (= state.phase :commit) state.done?)/(eventually (= state.phase :yield))/' \
      batch/small.fnl > batch/verify.fnl
    rejected "$checker" batch/system.fnl batch/domain.fnl --properties batch/verify.fnl
    expect "FAIL children-finish/reaching-commit-finishes"
    # A checking block is explored with its machine, and must leave some calls.
    success "$checker" "$repo/verification/fixtures/check-only/machine.fnl" "$repo/verification/fixtures/check-only/domain.fnl"
    expect "PASS tickets: 9 reachable states, 3 invariants"
    expect "PASS tickets input finish: 6 calls offered, 14 excluded by assumptions"
    sed 's/(assume :finish (holds? state.held input.id))/(assume :finish false)/' \
      "$repo/verification/fixtures/check-only/machine.fnl" > vacuous.fnl
    rejected "$checker" vacuous.fnl "$repo/verification/fixtures/check-only/domain.fnl"
    expect "FAIL tickets input finish: 0 calls offered"
    # An assumption may not hide every use of one action while its input looks covered.
    sed 's/^  (action finish .*/&\n  (action lost :finish (= state.open 0) {})/' \
      "$repo/verification/fixtures/check-only/machine.fnl" > hidden.fnl
    rejected "$checker" hidden.fnl "$repo/verification/fixtures/check-only/domain.fnl"
    expect "FAIL tickets action lost: every one of its 16 calls is excluded by assumptions"
    # Portable IR from any host is checked as a pair.
    for part in "" --checked; do
      (cd "$repo" && fennel hosts/fennel/bin/export.fnl $part verification/fixtures/check-only/machine.fnl) > "tickets$part.ir"
    done
    success "$checker" tickets.ir "$repo/verification/fixtures/check-only/domain.fnl" --checked tickets--checked.ir
    expect "PASS tickets: 9 reachable states, 3 invariants"
    sed 's/tickets/other/' tickets--checked.ir > other.ir
    rejected "$checker" tickets.ir "$repo/verification/fixtures/check-only/domain.fnl" --checked other.ir
    expect "the checked export is not of this machine, since its name differs"
    rejected "$checker" batch/system.fnl
    expect "usage: lemma-check"
    rejected "$checker" batch/system.fnl missing.fnl
    expect "cannot read missing.fnl"
    ;;
  --models)
    # The real launcher prints its banner before binding. Widen that
    # window and reject a proof request that beats the listening socket.
    cat > "$work/early-banner" <<'EOF'
#!/bin/sh
echo "server is running"
echo "$2" >> "$SERVER_STARTS"
sleep 1
exec "$REAL_APALACHE" "$@"
EOF
    cat > "$work/require-listener" <<'EOF'
#!/bin/sh
if [ "$1" = verify ]; then
  bash -c ': >/dev/tcp/127.0.0.1/"$1"' -- "${2##*:}" || exit 1
fi
exec "$REAL_QUINT" "$@"
EOF
    chmod +x "$work/early-banner" "$work/require-listener"
    success env SPEC_VERIFY_JOBS=4 SERVER_STARTS="$work/starts" \
      REAL_QUINT="${QUINT:-quint}" REAL_APALACHE="${APALACHE:-apalache-mc}" \
      QUINT="$work/require-listener" APALACHE="$work/early-banner" \
      "$verify" ticks.fnl "my bounds.fnl"
    [ "$(wc -l < "$work/starts")" -eq 2 ] || fail "expected one server per obligation"
    expect "simulation: 20 samples, up to 3 steps"
    expect "counter.inv_bounded (holds)"
    expect "counter bounded: allInvariants -> bounded-safe (3 steps)"
    expect "counter inductive: inductiveInv -> inductive"
    expect "verify: 2 obligations, 0 failed"
    cat "$log"
    success env APALACHE=missing-apalache "$verify" --simulate-only ticks.fnl "my bounds.fnl"
    expect "counter.inv_bounded (holds)"
    expect "inductive: skipped"
    rejected env APALACHE=missing-apalache "$verify" ticks.fnl "my bounds.fnl"
    expect "error: missing-apalache not found"
    sed 's/(<= state.n state.limit)/(< state.n state.limit)/' ticks.fnl > strict.fnl
    rejected "$verify" --out failed strict.fnl "my bounds.fnl"
    expect "counter.inv_bounded: expected holds, got violated (counterexample)"
    expect "counter bounded: allInvariants -> counterexample"
    expect "counter inductive: inductiveInv -> counterexample"
    [ -s failed/model.qnt ] || fail "lost requested model on violation"
    echo "verifier-test: strict bound refuted in simulation, bounded check and induction"
    ;;
  *) fail "use --offline or --models" ;;
esac
[ ! -e model.qnt ] && [ ! -e model ] && [ ! -e _apalache-out ] || fail "leaked output"
[ -z "$(ls -A "$TMPDIR")" ] || fail "temporary data left in $TMPDIR"
make -s -C "$repo" uninstall-verifier DESTDIR="$work/stage" PREFIX="/opt/lemma tools"
[ ! -e "$verify" ] && [ ! -e "$prefix/bin/lemma-check" ] && [ ! -d "$prefix/libexec/lemma-machines" ] || fail "incomplete uninstall"
echo "verifier-test: $1 passed"

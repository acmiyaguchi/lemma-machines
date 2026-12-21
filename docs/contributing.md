# Extending Lemma Machines

Start at the interface that your change uses.
[Hosts](../hosts/) turn source into [v1 machine data](../ir/README.md) and execute decisions.
[Conformance](../conformance/) compares hosts on the same cases.
[Verification](../verification/) consumes the machine and a finite domain.
[Examples](../examples/) own policy rules and independent expectations.

Run the following exercises in order from the repository root in `nix develop` with uv installed.
Use only trusted declarations and domain files.
The scratch directory holds the exports and the temporary checker.

## Add a host

Use the existing Hy implementation as a worked example of the interface to implement in `hosts/<language>/`.
Start by exporting the [counter](../examples/counter/machine.hy) to stdout and replaying the [handwritten trace](../ir/fixtures/traces/counter.trace).
A rejected export should exit with an error and leave stdout empty.

```sh
work=$(mktemp -d)
host() { PYTHONPATH=hosts/python uv run --project hosts/python --locked python -m lemma "$@"; }
host export examples/counter/machine.hy > "$work/counter.ir"
host replay "$work/counter.ir" ir/fixtures/traces/counter.trace > "$work/replayed.trace"
cmp ir/fixtures/traces/counter.trace "$work/replayed.trace"
if host replay "$work/counter.ir" ir/fixtures/traces/invalid.trace; then
  echo "invalid trace accepted" >&2
  exit 1
fi
make portable CASE=counter
```

For a new frontend, add its declarations beside the existing cases in the [case registry](../conformance/cases.py).
Add a runner under `conformance/` that invokes the new exporter and compares canonical v1 bytes after removing only source locations.
For a new runtime, send just the initialization arguments or pre-state and input to the runtime.
Compare the returned enabled names in order, selected action, failure class and successor with [independent expectations](../conformance/observations.py).
Reuse the same cases in both directions across hosts.
Include the clear and probe cases before moving on to turn.
Keep the new host's dependencies in its own environment and run its standalone tests without the other hosts installed.

## Add a checker for an IR and domain

This small coverage check rejects a domain that omits every overshooting add for the largest initial limit.
The checker consumes a v1 export and a domain table, so the source language does not matter.
It checks a property of the chosen inputs and makes no claim about reachability.

```sh
cat > "$work/coverage.fnl" <<'FNL'
;; Check that the counter domain exercises overshoot at every initial limit.
(local f (require :fennel))
(set f.path (.. "./hosts/fennel/src/?.fnl;./?.fnl;" f.path))
(local wire (require :lemma-machines.wire))
(local domain (require :verification.domains.domain))
(local [file bounds] arg)
(local machine (with-open [input (assert (io.open file))]
                 (wire.read :ir (input:read :*a))))
(local d (domain.build machine (f.dofile bounds)))
(each [_ params (ipairs d.params)]
  (assert (accumulate [found false _ input (ipairs d.inputs)]
            (or found (and (= input.type :add) (> input.by (. params 1)))))
          (.. "missing overshoot for limit " (. params 1))))
FNL
fennel "$work/coverage.fnl" "$work/counter.ir" examples/counter/domain.fnl
sed 's/:by \[0 4\]/:by [0 3]/' examples/counter/domain.fnl > "$work/small.fnl"
if fennel "$work/coverage.fnl" "$work/counter.ir" "$work/small.fnl" 2>"$work/error"; then
  echo "missing overshoot went undetected" >&2
  exit 1
fi
grep 'missing overshoot for limit 3' "$work/error"
```

Keep this counter-specific predicate with the example.
For a reusable checker, place the generic algorithm and regression cases under `verification/` and expose a root Make target.
Keep a rejected property distinct from a tool failure or an unavailable backend.
For transition checks, replay a witness independently and compare the decision as well as the final state.

## Add a worked example

A single file `examples/<name>.fnl` can return a table with a `run` function.
Try a small check of a fresh instance in a disposable checkout.

```sh
cat > examples/tick.fnl <<'FNL'
;; Check a boundary transition and a disabled input.
(import-macros {: defmachine} :lemma-machines.macros)
(local M {})
(local tick
  (defmachine tick
    (state {:n int})
    (input :tick {})
    (init [] {:n 0})
    (action once :tick (= state.n 0) {:n 1})))
(fn M.run []
  (let [before (tick.initial)
        input {:type :tick}
        after (tick.step before input)]
    (assert (= before.n 0))
    (assert (= after.n 1))
    (assert (= 0 (length (tick.enabled after input))))))
M
FNL
make examples EXAMPLE=tick
```

For a larger problem, follow [turn](../examples/turn/README.md).
Group the declarations, domain, contract, tests and mutations under one directory.
Describe the assumptions, property, counterexample and commands in its README.
Register its runner in [the example driver](../examples/run.fnl) and confirm the targeted command works.
The model drivers discover direct `machine.fnl` declarations with adjacent `domain.fnl` files.
If the example builds several variants dynamically, register it in [model-families.fnl](../examples/model-families.fnl) and test its runner separately.
Update the [reviewed inventory](m8-baseline.md) when adding a suite.
Run `make check` for offline regression coverage and `make check-machines` for the finite checks.
Report executable behavior, finite model results and mechanized proofs separately.

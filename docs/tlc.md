# TLA+ and TLC for sequential machines

**Keep both verification paths.**
TLC enumerates reachable states, checks finite induction and returns concrete counterexamples.
Quint supplies a separate encoding and handwritten fixture checks.
Keep Apalache on the existing Quint path for symbolic induction and bounded verification.
The prototype uses heterogeneous option tuples and TLC configuration features.
Using Apalache on this same TLA+ file would require checking its types and translating the configuration first.
No such compatibility claim is made here.

## Reproduce

```sh
nix develop -c make tlc
SHOW_TRACE=1 nix develop -c make tlc MACHINES=spec/machines/tutorial
nix develop -c make counts
nix develop -c make check-machines
```

The [TLC driver](../scripts/machines/tlc.fnl) uses TLC 2.19 from the pinned Apalache assembly, one worker and a 1 GiB heap.
It checks every machine directory by default and removes temporary files.
To keep a generated model for inspection, run the following in the Nix shell.

```sh
work=$(mktemp -d)
fennel scripts/machines/gen-tla.fnl spec/machines/turn/machine.fnl spec/machines/turn/domain.fnl "$work"
(cd "$work" && tlc -workers 1 -deadlock Machine)
(cd "$work" && tlc -workers 1 -deadlock -config Induction.cfg Machine)
```

## Interpretation

[The emitter](../src/lemma-machines/tla.fnl) accepts the elaborated machine and domain bounds.
It uses distinct prefixes and bytewise hex encoding for identifiers, and hex-encoded strings for literal equality.
Options are empty or singleton tuples, so absence and present false differ.
Each input is a shared record with a variant tag and typed fillers for unused fields.
Guards restrict dispatch by tag.
Initialization selects a parameter tuple and enforces requirements.
An empty parameter list produces one empty tuple.
Helpers without parameters are operator constants.
Successors use the first enabled action and copy unassigned fields from the snapshot.
The separate determinism predicate sums enabled guards for every input.

TLC records the one-based parameter or input index in `choice`.
The configuration uses `VIEW Projection` to count only the state record.
Neither dispatch nor a checked predicate depends on the previous choice.
Terminals have no next step, so `-deadlock` disables TLC's deadlock error.
There is no fairness or liveness claim.
`InDomain` is an invariant, so an escaping transition produces a failure.
Restricting the successor relation to the domain would hide that failure.

Reachability starts from actual initial states.
Induction starts separately from every domain state satisfying the entire conjunction, including determinism.
Closure checks every accepted input there.
A counterexample from this second run can start in an unreachable state.
The root has choice zero and replay uses its snapshot directly, without inventing an initializer.

[The parser](../spec/machines/tlc.fnl) handles TLC's initial violation and numbered state formats for these generated values.
[Replay](exploration.md) checks every snapshot and selected branch on both execution paths.
For overlap, TLC identifies the state where determinism fails.
Replay supplies an offending input there and checks its first-match successor.
Negative controls compare witness lengths with native breadth-first search.
When a mutant targets a named invariant, both searches check that predicate and domain membership.
For example, removing the budget guard on execute can expose overlap before the request with zero budget.
The unmodified machines always check the full conjunction.

## Measurements

One local run on macOS with the checked-in bounds gave these counts.
Candidate states are the entire state product.
Inductive states satisfy the conjunction before taking a step.

| Machine | Candidates | Inductive states | Reachable in TLC and native BFS |
|---|---:|---:|---:|
| Capped counter | 72 | 33 | 21 |
| Turn | 2,160 | 380 | 53 |
| Nullary initializer | 8 | 8 | 8 |
| Nullary single field | 3 | 3 | 3 |
| Shape control | 8 | 8 | 8 |
| Single field | 4 | 4 | 4 |

[The count check](../scripts/machines/counts.fnl) independently evaluates the generated Quint functions over sets for the counter and turn.
It starts from every valid parameter tuple and unions all accepted successors through the configured depth.
It requires the resulting set to be closed under another expansion and to match the native count.
Both passed at depths 8 and 12 respectively.
Ordinary Quint simulations sample runs and Apalache reports proof verdicts.
Neither supplies these exhaustive counts.

TLC and Quint agreed on all 13 mutant verdicts.
The 12 violations replayed in one to four steps.
The steering mutant survives both models, while the [independent steering contract](steering-contract.md) and three handwritten cases catch it.
TLC completed each base reachability and induction run in about 0–2 seconds by its whole-second timer.
In a separate integrated run, Apalache reported 18 seconds for counter induction and 17 seconds for the bounded check, and 38 and 29 seconds for turn.
These are individual observations with different startup costs and workloads.

To measure explicit induction growth, change only the turn domain's remaining-budget upper bound, leaving the 43 inputs untouched.
For example, in the Nix shell use the scratch directory above.

```sh
sed 's/:remaining \[0 3\]/:remaining [0 39]/' spec/machines/turn/domain.fnl > "$work/domain.fnl"
fennel scripts/machines/gen-tla.fnl spec/machines/turn/machine.fnl "$work/domain.fnl" "$work"
(cd "$work" && timeout 30s tlc -workers 1 -deadlock -config Induction.cfg Machine)
```

| Upper bound | Candidates | Observed induction result |
|---:|---:|---|
| 39 | 21,600 | 3,836 distinct states, completed in 16 seconds |
| 399 | 216,000 | Timed out during initialization at 30 seconds |
| 3,999 | 2,160,000 | Timed out during initialization at 30 seconds |

The timeout marks an incomplete search under a local interactive budget.
It establishes no universal threshold or safety verdict.
TLC fingerprints, finite integer support, the shared domain builder and the shared elaborator remain trusted.
Keep values within backend arithmetic limits.
These experiments do not verify the Lua compiler.

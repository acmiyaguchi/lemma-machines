# Cross-host conformance

The [case registry](cases.py) pairs host declarations with their shared expectations.
The [bridge](bridge.fnl) passes trusted exports to [independent replay](../verification/replay/conformance.fnl).
The [JavaScript runner](../hosts/typescript/ts_replay.py) returns observations for the [comparison code](comparison.py).
See the [contributor guide](../docs/contributing.md#add-a-host) to extend the matrix.

## Reproducing the checks

Run these from the repository root with uv on PATH.

```sh
nix develop -c make portable
nix develop -c make portable CASE=probe
nix develop -c make portable-models
nix develop -c make check-machines tlc
```

The first command runs unit tests and the full matrix.
Use `CASE` to select one name from the table below or queens.
Both frontends feed both the Python backend and the Lua emitter through portable data.
The Lua bridge also compares the independent interpreter on every replay.
The full run copies only the Python module and exported counter and turn artifacts into a separate directory and replays with an empty executable search path.
[Handwritten observations](observations.py) check ordered enabled names, first match, fresh snapshot updates and failures.
Negative controls change a guard, select the wrong branch with the same successor, and change a failure class.

The model targets supply separate evidence.
The first model target uses Hy counter data with the tutorial domain for Quint simulation, Apalache and TLC (21 reachable states and 33 distinct states in the induction run).
It also fetches the pinned upstream N=4 model and compares its TLC boards.
Set `TLA_EXAMPLES` to reuse a reference cache.
The last command runs the existing Fennel regression and verification suites.

Run `nix develop .#typescript -c make typescript-check` to include the optional [TypeScript frontend](../hosts/typescript/README.md) and JavaScript runtime.
This solver-free command uses the same checker, trees and observations, followed by exhaustive replay of every case with a finite domain.
It also requires the TypeScript cases together to use every form the reader can produce.
The separate `turn-correspondence` target checks the [finite turn models](../docs/preservation.md#what-carries-over-to-turn).

### Shared cases

Run `nix develop -c make portable` for all paired cases or add `CASE=probe` to focus on evaluation order and types.
A case has a name, trusted surface declarations, any expected typed nodes or rejections, and a handwritten [v1 trace](../ir/README.md#trace-records).
The [runner](conformance.py) checks each Fennel export for stable bytes, reads each export back and compares canonical trees after removing only `at`.
Agreement between hosts alone cannot establish the intended semantics.

| Case | Fennel | Hy | Optional TypeScript | Independent checks |
| --- | --- | --- | --- | --- |
| clear | [clear.fnl](../ir/fixtures/clear/machine.fnl) | [clear.hy](../ir/fixtures/clear/machine.hy) | [clear.ts](../ir/fixtures/clear/machine.ts) | Entire normalized tree, omission, clearing and priority with identical successors |
| probe | [probe.fnl](../ir/fixtures/probe/machine.fnl) | [probe.hy](../ir/fixtures/probe/machine.hy) | [probe.ts](../ir/fixtures/probe/machine.ts) | Enum and option joins, simultaneous swap, present false, eager and lazy operands, overflow and later guard failure |
| counter | [machine.fnl](../examples/counter/machine.fnl) | [counter.hy](../examples/counter/machine.hy) | [counter.ts](../examples/counter/machine.ts) | Exact fill, overshoot, reset, malformed calls and integer limits |
| requests | [machine.fnl](../examples/turn-requests/machine.fnl) | [machine.hy](../examples/turn-requests/machine.hy) | [machine.ts](../examples/turn-requests/machine.ts) | Outputs in order, and 2,279 reachable calls |
| approval | [policy.fnl](../examples/approval/policy.fnl) | [policy.hy](../examples/approval/policy.hy) | [policy.ts](../examples/approval/policy.ts) | Named sets, records in queues, planted faults and 2,520 reachable calls |
| mailbox | [policy.fnl](../examples/mailbox/policy.fnl) | [policy.hy](../examples/mailbox/policy.hy) | [policy.ts](../examples/mailbox/policy.ts) | Seven chosen calls, since all of them would take too long |
| dispatch | [machine.fnl](../verification/fixtures/dispatch/machine.fnl) | [machine.hy](../verification/fixtures/dispatch/machine.hy) | [machine.ts](../verification/fixtures/dispatch/machine.ts) | Conditional and repeated outputs, and 63 reachable calls |
| queues | [machine.fnl](../verification/fixtures/queues/machine.fnl) | [machine.hy](../verification/fixtures/queues/machine.hy) | [machine.ts](../verification/fixtures/queues/machine.ts) | Removal, search and options in records, and 2,596 reachable calls |
| tickets | [machine.fnl](../verification/fixtures/check-only/machine.fnl) | [machine.hy](../verification/fixtures/check-only/machine.hy) | [machine.ts](../verification/fixtures/check-only/machine.ts) | A checking block, compared as shipped and as checked, and run through `lemma-check` |
| board | [queens.fnl](../examples/problems/queens.fnl) | [queens.hy](../hosts/python/lemma/queens.hy) | [queens.ts](../examples/problems/queens.ts) | Generated names and ranges |
| turn | [machine.fnl](../examples/turn/machine.fnl) | [turn.hy](../examples/turn/machine.hy) | [turn.ts](../examples/turn/machine.ts) | Steering after a refusal, aborted calls, provider errors, cap and tool dispatch |

Hy and TypeScript share one [elaborator](../hosts/python/lemma/elaborate.py), and Fennel has its own.
[`surfaces.py`](surfaces.py) prints every Fennel machine in the repository, and 150 random ones, as Hy and compares the two results byte for byte.
Half of the random machines have a checking block, and both the shipped and the checked machine must match.
It also requires both to reject the same invalid machines for the same reason, and to disagree under each of nine planted faults.

The [elaboration cases](elaboration.py) give expected records directly, without calling either checker to construct them.
For example, the two branches of `(if input.keep :yes :no)` infer a sorted enum even though the destination field accepts any string.
Each rejection row gives a class, one source substitution per host and the diagnosis both must give.
The Fennel exporter must also exit unsuccessfully without writing partial output.
Controls change a literal's inferred type and reverse two actions with the same update.

The [observations](observations.py) use independent queries, so a pre-state need not be reachable.
In `clear`, the event below starts with a present false flag and ends with it absent.
The selected name distinguishes this result from choosing the second action.

```python
dict(pre=[7, [False]], input="clear", args=[],
     enabled=["preferred", "fallback"], action="preferred", post=[7, []])
```

An initializer uses `init` in place of `pre`, `input` and `args`.
A failed operation supplies `failure` in place of the successor and selected name.
Omit `enabled` when the separate query fails, even if the step succeeds.
The [portable tests](../hosts/python/test_portable.py) deliberately substitute the wrong selected name without changing the returned state.
These sampled expectations are separate from [exhaustive finite validation](../docs/preservation.md).

### N-Queens

[The Hy declaration](../hosts/python/lemma/queens.hy) uses a row count and N column slots in 0 through N.
Zero marks an empty slot and each input places one queen in a column from 1 through N.
State identity includes the row count and every slot.
The matrix compares exact sorted sets, checks occupied columns and diagonals independently in Python and replays five observations from a missing diagonal constraint.
The two N=4 solutions are 2413 and 3142.

| N | Prefixes including empty | Boards | Fennel → Lua | Fennel → Python | Hy → Lua | Hy → Python |
|---|---:|---:|---:|---:|---:|---:|
| 4 | 17 | 2 | 0.541 s | 0.257 s | 0.490 s | 0.177 s |
| 8 | 2,057 | 92 | 0.954 s | 1.162 s | 0.893 s | 1.137 s |

These are wall times from one local run after frontend export.
Lua includes bridge process startup and Python runs in process.
The finite comparisons give no guarantee for other sizes or all machines.

## Portability findings

The first host difference is truthiness.
Lua treats zero and the empty string as true while Python treats both as false.
Python also equates True with 1 and Lua distinguishes them.
Letting either behavior leak through a strict boolean boundary is a backend bug.
The portable adapters check types before execution, evaluate default arguments eagerly and keep conditional branches lazy.
Absent options use empty slots and present false uses a singleton containing false.
A step uses the first match even if a later guard fails during the separate enabled query.

The integer width was a backend choice left open by the format.
Both adapters enforce signed 64-bit integers from −2⁶³ through 2⁶³−1, including intermediate additions and subtractions.
Out-of-range arguments are malformed and arithmetic overflow is an evaluation failure.
A failed initialization requirement and a disabled input have separate failure classes.
These checks are opt-in for Lua through [the portable adapter](../hosts/fennel/lua.fnl).
The original Fennel macro retains its caller assumptions and native Lua arithmetic.

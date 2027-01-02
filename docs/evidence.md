# What is checked, and how to run it

Run these from the repository root with Nix flakes enabled.
The Python and TypeScript checks also require [uv](../hosts/python/README.md).
[CI](../.github/workflows/check.yml) runs the fast ones on every push and the solver ones weekly.

| Question | Command |
| --- | --- |
| Do the offline tests, fixtures, negative controls, package checks and five search examples pass? | `nix develop -c make check` |
| Do Fennel and Hy agree across Lua and Python? | `nix develop -c make portable` |
| Does JavaScript agree on the shared cases and finite queries? | `nix develop .#typescript -c make typescript-check` |
| Do the generated Quint models pass simulation, Apalache checks, fixtures and mutations? | `nix develop -c make models` |
| Do all the offline checks, Quint checks and external verifier tests pass? | `nix develop -c make check-machines` |
| What does TLC find from initialization and from invariant states? | `nix develop -c make tlc` |
| Do the counter's native decisions agree with Quint and TLC? | `nix develop -c make correspondence` |
| Does the batch checking block agree with Quint and TLC in a small domain? | `nix develop -c make batch-correspondence` |
| Do the Hy counter models and pinned Queens comparison pass? | `nix develop -c make portable-models` |
| Do the TypeScript checks, isolated consumer and model comparisons pass? | `nix develop .#typescript -c make typescript` |
| Do the [counter properties](../examples/counter/verify.fnl) hold natively and agree with TLC? | `nix develop -c make verify-tlc` |
| Do accepted turn replies satisfy the steering rule and stop only in allowed phases? | `nix develop -c make verify-tlc MACHINE=examples/turn` |
| Does Chord eventually stay ideal under each scheduler? | `nix develop -c make chord-progress` |
| Do the separate Lean theorems check? | `nix develop -c make proofs` |

For targeted runs, use `MACHINES=examples/counter` with `make models`, `CASE=turn` with `make typescript-check` or `EXAMPLE=chord` with `make examples`.

## Worked problems

Run `nix develop -c make examples` for the five offline searches.
[Reproduction instructions](../examples/README.md) cover individual runs, trace replay and pinned reference downloads.

| Problem | Local result | Independent reference comparison |
| --- | --- | --- |
| [N-Queens](../examples/problems/queens.fnl) | 92 distinct eight-queen solutions | Exact solutions at N=4 |
| [Two-phase commit](../examples/problems/commit.fnl) | 56 states and a stalled coordinator witness | All 12 participant pairs |
| [Klotski](../examples/problems/klotski.fnl) | Shortest path of 116 one-cell moves | Legal successor sets at four positions |
| [Single-decree Paxos](../examples/problems/paxos.fnl) | Agreement in 3,921 states | All 169 vote and choice projections |
| [Chord](../examples/chord/README.md) | A split in the original protocol and one ordered ring in every reachable corrected state at two bounds | Three original Alloy traces and 27 scheduled corrected transitions |

Use `nix develop -c make examples-tlc` for the first four reference comparisons and `nix develop .#alloy -c make chord-alloy` for Chord.

## Limits of the evidence

Standalone Fennel generation uses the same emitter as the macro; its consumer tests check selected helper exports and runtime independence, but do not prove the emitter correct.

Use trusted machine sources and domain files.
Integer overflow is an evaluation failure, which the [checked macro](machine-language.md#checked-execution) and portable adapters report.
The default Lua step skips that check and trusts its caller.
Model proofs cover the chosen domains and assumptions.
The [batch example](../examples/batch/README.md) shows when a machine can replace a handwritten Quint or TLA+ model and when it cannot.
The [mailbox example](../examples/mailbox/README.md) has queues with no limit in production and a small one in each check.
The [Fennel verification grammar](verification-grammar.md) supports finite temporal checks under explicit scheduling and fairness assumptions.
A [checking block](machine-language.md#checking-blocks) covers only calls that keep its assumptions, and a decision that breaks no stated law passes.
When checking two portable exports, a stronger guard can look like an assumption even if the files came from different revisions.
Regenerate both together.
Transition properties cover accepted steps, so a separate contract is needed to require acceptance.
Nested temporal formulas can require exponentially many states.
Finite safety refinement leaves progress under the caller’s scheduler open.
Compiler correctness, host effects and general liveness remain open.
The [Lean proofs](preservation.md#mechanized-proofs) cover a small stack compiler and handwritten counter definitions.

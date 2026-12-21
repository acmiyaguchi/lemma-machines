# Quint and Apalache for sequential machines

The [Quint adapter](../verification/quint/quint.fnl) translates a checked machine and a finite domain into pure decision functions and a driver that chooses inputs.
Quint can evaluate individual decisions or sample executions.
Apalache checks symbolic obligations over the generated model.
These answer different questions, even when the same predicate appears in each check.

## Reproduce

Run from the repository root with Nix flakes enabled.

```sh
nix develop -c make models MACHINES=examples/counter
nix develop -c make counts MACHINES=examples/counter
nix develop -c make correspondence
```

The first command runs simulation, proofs, fixture comparisons and source mutations.
Set `MACHINES_VERIFY=0` to skip the Apalache obligations in `make models`.
The remaining checks still run Quint.
Omit `MACHINES` to run the [discovered suites](../verification/machines/discovery.fnl).

To inspect a generated counter, enter `nix develop` and use a scratch directory.

```sh
work=$(mktemp -d)
fennel verification/machines/gen.fnl examples/counter/machine.fnl examples/counter/domain.fnl "$work"
cat "$work/checks.tsv" "$work/verify.tsv"
grep -E 'enabledCount|actionOf|inductiveInv|allInvariants' "$work/model.qnt"
```

The [generator](../verification/machines/gen.fnl) writes all three files.
The normal [model driver](../verification/machines/check.fnl) removes its temporary directory after the checks.
Keep generated files out of version control.

## From a decision to an execution

`initOk` tests the initialization requirements and `initial` computes the initial record.
The driver chooses a tuple from the declared parameter choices and requires `initOk`.
The [counter domain](../examples/counter/domain.fnl) allows limits one through three.

Each action supplies a guard and an update function.
Guards test the input tag, so the shared input record can use typed fillers for fields belonging to other variants.
Updates read the old state and preserve omitted fields.

| Pure function | Meaning for state `s` and input `i` |
| --- | --- |
| `accepts(s,i)` | At least one guard holds |
| `enabledCount(s,i)` | Number of matching actions |
| `actionOf(s,i)` | First matching name, or `"none"` |
| `successor(s,i)` | First matching update, or `s` when disabled |

A disabled query has a fallback value so the pure function is defined everywhere in its input domain.
The driver requires `accepts` before taking an input.
An accepted action that preserves the state still records its own name in `last`.
If every input is disabled, the driver keeps `s` unchanged and records `"stutter"` in `last`.
The [native explorer](exploration.md) records a terminal there, and [TLC](tlc.md) has no input edge.
This distinction matters when comparing traces or discussing progress.

## Three levels of evidence

The generated `deterministic` predicate checks `enabledCount(s,i) ≤ 1` for every input in `INPUTS` at the current state.
`allInvariants` conjoins this predicate with every invariant declared by the machine.

| Check | Starting points and scope | Meaning of success |
| --- | --- | --- |
| Quint simulation | Sampled runs from generated initialization | No sampled run violated the checked predicate |
| Apalache bounded safety | All modeled executions from initialization up to the requested depth | `allInvariants` holds through that depth |
| Apalache induction | Initialization and one-step preservation from every state satisfying the induction hypothesis | The hypothesis holds at every reachable depth under these model assumptions |

The [simulation runner](../verification/quint/scripts/check.fnl) reads `checks.tsv`.
Its sampling settings are separate from the proof depth.
The [proof runner](../verification/quint/scripts/verify.fnl) reads `verify.tsv`.
For the counter, the bounded obligation uses eight steps.

The inductive predicate is stronger than the bounded safety predicate.
The equation below makes the dependencies explicit.
In the generated Quint module, `allInvariants` and `inductiveInv` are `val` definitions that read the current state variable `s`.
Only `inductiveInv` also reads the action label `last`.

```text
inductiveInv(s,last) = (∀ field f: s.f ∈ S_f) ∧ last ∈ LAST ∧ allInvariants(s)
```

The base case checks this at initialization.
The step case assumes it before a modeled transition and requires it afterward.
The action `inductiveStart` makes that assumption by choosing a value for each field separately.
Building the set of all typed states instead made Apalache [enumerate their product](research-journal.md#2026-12-21--why-was-induction-slow).
This checks closure of the declared state domain as well as the invariants.
A step counterexample may start at an unreachable state satisfying the hypothesis.
A timeout, unsupported model or tool error leaves the obligation unresolved.
The proof covers the generated encoding and its arithmetic assumptions.
See [when it transfers to the application](preservation.md#contract).

## Checks against independent expectations

The model driver translates eligible [handwritten cases](machine-language.md#fixtures) into state-independent assertions about the pure functions.
For example, a transition can check expected guards, their total count, the selected name and a supplied successor.
The driver also negates the first case and requires a violation.
A passing negative control would indicate that the harness missed the discrepancy.

The [counter mutants](../examples/counter/mutants.tsv) deliberately introduce overlap, overshoot and a stale note.
The driver simulates each changed declaration and requires the expected verdict.
A surviving mutant can expose a gap in the specification.
For example, the [steering rule](steering-contract.md) catches an incorrect transition that satisfies the generated state invariants.

## Counts and correspondence

[Fixed-point comparison](../verification/machines/counts.fnl) expands reachable sets in Quint, checks that another expansion adds no states and compares the count with native search.
Equal counts can conceal different decisions.
The [relation comparison](../verification/correspondence/quint-relation.fnl) checks the parameter and input sets, initializations and every reachable query against native observations.

For the counter, 172 Quint assertions cover one domain comparison, three initializations and 168 queries.
The comparison targets the pure functions and excludes the nondeterministic driver and terminal stutter.
The [TLC comparison](preservation.md#finite-model-evidence) independently compares the accepted edges in both directions.
The [turn comparison](preservation.md#model-correspondence) groups multiple queries into each assertion, so the assertion count alone does not measure coverage.

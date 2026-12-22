# What a machine check establishes

This note covers steps 1 to 3 of the [reading path](README.md#the-math-in-order), which also lists the symbols.

A sequential machine answers one question at a time.
Given a state and an input, which action runs and what state does it produce?
Verification asks whether a property holds across a set of such decisions.
The bridge between the two questions is a **labeled transition** that retains the input and selected action as well as both states.

This note describes the shipped language.
See the [language reference](machine-language.md) for syntax, [expression semantics](semantics.md) for typing and evaluation, and [preservation](preservation.md) for the evidence behind each comparison.

## From declarations to decisions

The [frontends](elaboration.md) elaborate restricted source into typed records.
An action has a name, an input tag, a guard and a set of assignments.
The [v1 format](../ir/README.md) specifies how to exchange the records and observations.
A host can run a machine without writing an interchange file.

Let `P` be the parameter tuples, `S` the complete typed states and `I` the tagged inputs of a machine.
Each input carries only its variant's fields.
The following definitions assume well-typed calls and successful expression evaluation.

- `init(p)` checks the requirements in order and constructs a state if all hold.
  The first false requirement rejects initialization and supplies no root.
- `E(s,i)` is the list, in declaration order, of actions matching the tag of `i` whose guards hold at `(s,i)`.
- `U(a,s,i)` is a fresh state.
  Evaluate all assignments of `a` against the same pre-state `s` and input `i`.
  Copy every unassigned field from `s`.

The executable transition relation is

```text
s -- i / a --> t    iff    E(s,i) is nonempty,
                           a is its first action,
                           t = U(a,s,i).
```

The [Fennel emitter](../hosts/fennel/src/lemma-machines/fennel.fnl) and [reference interpreter](../verification/reference/interpreter.fnl) implement this rule independently over the shared IR.
The public Fennel `step` returns the successor.
The comparison tools also observe the selected name through `step-with-action`.

| Matching actions | Executable observation | Verification consequence |
| --- | --- | --- |
| Zero | `enabled` returns an empty list and `step` raises | The input contributes no edge |
| One | `step` returns that action's successor | The input contributes one edge, even if the state is unchanged |
| Several | `enabled` lists every match and `step` uses the first | The overlap violates the generated determinism predicate |

First-match execution therefore gives a unique decision even for overlapping guards.
The model demands the stronger property `length(E(s,i)) ≤ 1` for each checked state and input in the declared domain.
It permits disabled inputs.
A refused tool request in [turn](../examples/turn/README.md) is an accepted transition into a refusal phase.

### Errors and observations

The two queries can fail independently.
`enabled` evaluates all relevant guards, whereas `step` can stop at the first match before a later guard raises.
Malformed records, a failed requirement, a disabled input and arithmetic overflow have different meanings.
The [call boundary](semantics.md#call-boundary) gives the rules for each runtime.
For correspondence we require intermediate arithmetic to fit the compared backends and keep evaluation failures outside the successful transition relation.

## Worked example: an exact-limit add

Start the [counter](../examples/counter/machine.fnl) with limit three, add one, then add two.
The second call tests the boundary between two actions.

| Stage | Observation |
| --- | --- |
| Source | `room(count, limit)` computes `limit − count`, so the remaining room is two |
| Typed IR | The `add-below` guard uses strict less-than and `add-to-limit` uses greater-than-or-equal on the same integer operands |
| Execution | With `count = 1` and `by = 2` only `add-to-limit` matches |
| Update | The result has `count = 3`, `limit = 3`, `mode = stopped` and `note = "limit"` |
| Quint | `accepts` holds, `enabledCount` is one, `actionOf` selects `add-to-limit` and `successor` gives that record |
| TLC correspondence | The [observer](../verification/correspondence/tlc-relation.fnl) records the add edge from the counting state to the stopped state with action `add-to-limit` |

The base [TLA+ model](tlc.md#interpretation) records the input index in `choice` and projects onto the machine state for counting.
For correspondence, the observer removes `VIEW Projection` and adds `taken` so distinct inputs and selected actions remain visible.

Change the first comparison to less-than-or-equal, as in the [first source mutant](../examples/counter/mutants.tsv).
Both guards now hold.
The executable step selects `add-below` and still produces count three, but leaves the mode counting.
Checking only the count would miss both the overlap and the wrong phase.
The [clear case](../conformance/README.md#shared-cases) goes further by making two actions return identical states, so even a complete successor comparison misses the wrong selection.

Run the following from the repository root.

```sh
VALIDATE=1 nix develop -c make explore MACHINE=examples/counter
nix develop -c make correspondence
nix develop -c make models MACHINES=examples/counter
```

The [domain](../examples/counter/domain.fnl) has three valid initial tuples and eight inputs per state.
The [search](exploration.md#independent-checks) finds 21 reachable states, 51 accepted edges and 117 disabled queries.
The [correspondence checks](preservation.md#finite-model-evidence) compare roots and decisions and deliberately remove and add an edge to test the comparison.
The model run checks the generated invariants, 14 handwritten cases and three source mutants.
It also negates the first fixture expectation and requires a violation to confirm that the comparison detects a disagreement.

## Reachability, safety and progress

Choose finite parameter values `P_D`, candidate states `S_D` and inputs `I_D`.
Let `R₀` contain every successful initializer result for `P_D`.
For a set of states `X`, define `Post(X)` using all accepted inputs in `I_D`.

```text
Post(X) = { t | s ∈ X and i ∈ I_D and s -- i / a --> t for some a }
Rₙ₊₁    = Rₙ ∪ Post(Rₙ)
```

The [native explorer](../verification/exploration/explorer.fnl) checks state membership rather than silently dropping successors outside `S_D`.
It keeps full state, since two turns in the same phase can have different remaining budgets.
A nonempty search that drains its queue without a failure finds the reachable fixed point.
A state cap or a property violation can stop it early.
With unit-cost inputs, the first predecessor recorded by breadth-first search gives a shortest witness to a discovered state.

A **safety** property rules out a bad state or transition.
For a state predicate `Inv`, reachability checks `Inv(s)` at every reachable state.
Induction checks that every root satisfies `Inv` and that each allowed step from any state satisfying the induction hypothesis preserves it.
An induction counterexample can begin in an unreachable state.
[Quint and Apalache](quint.md) and [TLA+ and TLC](tlc.md) encode these obligations differently.

The [verification grammar](verification-grammar.md) defines how to check temporal claims on finite graphs under explicit assumptions.
A **liveness** property asks whether something eventually happens along executions.
A state with no enabled input in the chosen domain may be a successful terminal or may need an input the domain omits.
Interpreting it requires an environment contract.
For [Chord](../examples/chord/README.md#delivery-and-recovery), every reachable corrected state at two bounds has a path to an ideal ring after churn stops.
The [progress checks](progress.md) find a counterexample under strong fairness per maintenance tag and establish eventual stability under serialized draining and round-robin turns at both bounds.

## When a model result applies to an application

Let `B(x,s)` relate a runtime state `x` to a model state `s`, for example by decoding optional fields and ignoring model bookkeeping.
A forward simulation is sufficient for transferring an invariant from the model to accepted application steps under these conditions.

1. Every allowed application initialization has a related model root.
2. Whenever `B(x,s)` holds, each accepted application call from `x` has a matching model step from `s` with the corresponding input, selected name and related successor.
3. The model invariant implies the desired application predicate on related states.

Induction on accepted calls now gives the application predicate.
Rejected calls also need to leave caller data unchanged, and the host must use the returned state without intervening edits.
To claim the same availability of inputs in both systems, compare disabled decisions in both directions too.
The [counter and turn checks](preservation.md) exercise these conditions on finite domains.
They leave other machines, out-of-domain calls, external effects and arbitrary host code outside the argument.

## What stays trusted

| Evidence | What can still go wrong |
| --- | --- |
| Compiled execution agrees with the interpreter | Both read the same elaborated IR, so a dropped guard can affect both |
| Independent fixtures and contracts pass | The handwritten expectations may omit a case or state the wrong policy |
| Host exports agree after removing locations | Normalization and shared validators can hide a common error |
| Model checks and relation comparisons pass | The domain, translations, observation code and solver must represent the intended problem faithfully |
| Lean accepts the [two theorems](preservation.md#mechanized-proofs) | The formal definitions still need a verified connection to the production implementations |

The [steering contract](steering-contract.md) illustrates why these checks complement one another.
The interpreter faithfully reproduces a mutation that retains earlier refusals, and all generated state invariants still hold.
An independent pre-state, input and post-state rule rejects that transition.

## Proposed extensions

[Composition and scheduling](extensions.md) are design proposals.
A machine can describe requests as [outputs](machine-language.md#outputs), and the host still performs them and schedules calls.

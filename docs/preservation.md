# Semantic preservation

[Milestone 6](https://github.com/acmiyaguchi/lemma-machines/issues/29) asks which guarantees about a model apply to a policy running in an application.
For the capped counter and turn policy, a state invariant transfers over the checked inputs if the application starts at a corresponding root, each call follows the same labeled transition and the predicate means the same thing on both states.
Induct on the number of accepted calls.
The initial state satisfies the predicate, every accepted call stays in the relation and a disabled call leaves caller data unchanged.
The argument assumes that the application uses the returned state without intervening edits and satisfies the [arithmetic and record assumptions](semantics.md#sufficient-conditions-for-agreement).
It gives no liveness guarantee or guarantee about effects performed by the caller.

## From source to decisions

The [Fennel macro](../hosts/fennel/src/lemma-machines/macros.fnl) elaborates the [tutorial](../examples/counter/machine.fnl) and emits Lua.
The [Hy macro](../hosts/python/lemma/macros.hy) passes the [Hy declaration](../examples/counter/machine.hy) through the portable checker and compiles generated Hy forms for Python.
The [TypeScript reader](../hosts/typescript/capture.cjs) inspects a [typed declaration](../examples/counter/machine.ts) and shares the portable checker with Hy.
The [JavaScript backend](../hosts/typescript/runtime.cjs) compiles the resulting data to closures.
The three [v1 exports](../ir/README.md) agree byte for byte after removing only source locations.
The [shared cases](../conformance/README.md#shared-cases) also check handwritten trees because shared normalization can hide an error.

For example, start at limit three and add one, then two.
The second add exactly fills the remaining room.
Only `add-to-limit` is enabled and the successor has count three, mode stopped and note limit.
Changing the first guard to accept equality keeps the same count but enables both actions and selects `add-below`.
The handwritten trace catches the wrong decision in JavaScript and TLC rejects the mutated TypeScript export for overlap.

| Evidence | What was checked | Remaining assumptions |
| --- | --- | --- |
| Handwritten replay | 16 counter observations for all three exports on portable Lua and Python, plus the TypeScript export on JavaScript | Expected cases, trace adapters and untested source forms |
| Exhaustive execution | The [bridge](../conformance/bridge.fnl) checks the interpreter on TypeScript IR against compiled Fennel, then replays 3 initializations and 168 queries on portable Lua, Python and JavaScript | Native domain enumeration, state identity, runtime and comparison code |
| Quint and Apalache | Fennel and Hy models pass simulation, induction and eight-step safety checks | Domain tables, invariant translation, adapter and solver |
| TLC | Hy and TypeScript exports give 21 reachable states and 33 states in separate induction runs | Domain tables, TLA+ adapter and checker |
| Relation comparison | The Fennel counter's native roots and decisions agree with Quint and TLC under the projections below | Observation code, graph decoding and the common IR |
| Lean | `preservation` checks a typed stack compiler and `Counter.agrees` checks two handwritten counter definitions | Lean kernel, chosen definitions and their unverified connection to the repository |

The [tutorial domain](../examples/counter/domain.fnl) includes counts 0–3, limits 1–3, both modes, and notes absent, manual or limit.
The input choices are add 0–4, reset and stop with absent or manual reason.
The checks support count bounds, counting strictly below the limit, notes only while stopped and at most one enabled action per input in this domain.
Outside the domain the handwritten cases test selected behavior, including checked overflow on an unreachable state.
No theorem connects the host compilers or the complete generated programs to these models.

## Contract

Use well-typed positional initialization arguments, complete state records and declared input variants with their own fields.
Missing options mean absence.
Malformed records are outside the comparison, even if compiled Lua happens to accept them.
Compare the first rejected requirement by index or every initialized field, before deduplicating roots.
For each state and input compare two observations independently.

* `enabled` returns all matching names in declaration order.
* `step` takes the first match and returns its name and a fresh successor, or rejects the disabled input.
  Evaluate every assigned field against the same snapshot and carry unassigned fields forward.
  Swapping (1, 2) gives (2, 1).
  Reading the new first field would give (2, 2).

Both backends receive separate copies.
The [differential runner](../verification/replay/differential.fnl) compares the arguments after the calls, including rejected calls.
This detects observable changes at return and leaves transient writes and object identity outside the check.
An evaluation error on typed comparison data fails validation, even when both sides raise.

Three cases distinguish this from successor equality.

* If both `first` and `second` swap the same fields, both names must appear in that order and the selected name must be `first`.
* If the first guard succeeds and evaluating the next guard raises, the probe raises but the step can still succeed.
  For example, an invalid missing numeric field used only by that later guard can expose this distinction in Lua.
  This diagnostic example falls outside the typed finite relation.
* Absence and present false encode as `(seq)` and `(seq false)`.
  Defaulting to true gives true for the former and false for the latter.

Assume exact integer operations with every intermediate representable by all compared backends.
Default Lua 5.4 integer operations can wrap and TLC has bounded integer operations.
Neither phenomenon occurs at these bounds.
The checker trusts the elaborator, finite domain construction, record comparison and the host runtimes.
A shared front-end mistake can survive every comparison, so keep the independent fixtures and source mutants.

## Direct refinement and state projection

The [finite refinement checker](../verification/correspondence/refinement.fnl) observes successful initialization and completed calls.
Run `nix develop -c make test TESTS=verification/correspondence/refinement_test.fnl` for the [worked checks](../verification/correspondence/refinement_test.fnl).

`direct(src, bounds)` checks compiled Lua against the reference interpreter under the identity mapping on records.
Each successful concrete initialization must produce the corresponding abstract state.
For each reachable record and input it compares the enabled names, selected action, rejection and successor, plus observable changes to caller data.
This agreement is stronger than one-way inclusion on the compared finite decisions.
Under the caller and arithmetic assumptions above, induction on accepted calls gives inclusion of finite execution prefixes.
This is translation validation for those declarations and domains.
It leaves the compiler theorem and host effects open.

For different representations, build two finite graphs with `relation(src, bounds)` and pass them to `project(concrete, abstract, state, label)`.
The two pure mapping functions in the test hide preparation and project publication to a single abstract step.

```fennel
(fn state [s] {:ready s.done})
(fn label [input action]
  (if (= input.type :commit) (values {:type :finish} :complete) :internal))
```

Every projected concrete root must be an abstract root.
Each visible input record and selected action must label an abstract edge with the projected endpoints.
An internal edge must preserve the entire projected state.
A visible edge must emit the same outputs as the abstract edge, in the same order, and an internal edge must emit none.
Pass a fifth argument to map each concrete output list first, for example to drop log messages.
Failure returns the reason and a concrete replay trace.
The projection check covers accepted edges and permits extra abstract choices.
Use the direct check when rejected calls and their diagnostics are observable.

Safety refinement alone allows the concrete worker to spin forever while its abstract state remains unchanged.
The test finds that loop and rules it out with weak fairness on commit.
To transfer liveness, every admissible concrete execution must project to an execution allowed by the abstract scheduling and delivery assumptions.
In particular, infinite hidden work must not starve required visible progress.
The [Chord overwrite loop](../examples/chord/README.md#convergence-after-churn) preserves legal steps and strong tag fairness while starving delivery of an individual notification.
The [delivery observer](../examples/chord/delivery.fnl) distinguishes which occurrence was replaced.

## Reproduce

```sh
nix develop -c make check
nix develop -c make portable
nix develop .#typescript -c make typescript-check CASE=turn
nix develop .#typescript -c make turn-correspondence
nix develop .#typescript -c make typescript-consumer
nix develop .#typescript -c make typescript
VALIDATE=1 nix develop -c make explore
VALIDATE=1 nix develop -c make explore MACHINE=examples/turn
nix develop -c make correspondence
nix develop -c make models
nix develop -c make portable-models
nix develop -c make proofs
```

### Observed Lua behavior

The [explorer](../verification/exploration/explorer.fnl) compares compiled Lua with the independent interpreter before enqueueing successors.
A disagreement includes the shortest discovered prefix (parameter choice followed by input choices), the failing one-based query index and its arguments and first differing value.
An initialization mismatch has an empty prefix.
A state limit, escape, missing roots, invariant failure or overlapping guards precludes a complete result.

| Domain | Parameter tuples | Distinct roots | Reachable states | Queries | Disabled | Accepted |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| [Counter](../examples/counter/domain.fnl) | 3 | 3 | 21 | 168 | 117 | 51 |
| [Turn](../examples/turn/domain.fnl) | 9 | 6 | 53 | 2279 | 1935 | 344 |

The [negative controls](../verification/replay/preservation_test.fnl) edit emitted forms after elaboration.
The overlapping swap example isolates runtime priority from the separate determinism check.
An incorrect reset to one at limit two survives all invariants.
After initializing with two and adding two, reset must return count zero.
The validator reports the wrong field even though counting at one is legal.

### Finite model evidence

The default `make correspondence` target runs the [correspondence driver](../verification/correspondence/check.fnl) on the counter with limits 1 through 3, adds 0 through 4, reset and stops with absent or manual reason.
The native search must finish and reject overlaps.
Compare all roots and all eight inputs from every reachable state, including disabled ones.
Equality at every root and closure under the same labeled successors rule out both missing and extra reachable edges.

* The [Quint comparison](../verification/correspondence/quint-relation.fnl) runs 172 deterministic assertions over the generated pure definitions.
  One checks the parameter and input sets, three check initialization and 168 check acceptance, guard membership and count, selected name and every accepted successor.
  Disabled inputs have zero enabled guards, action label `none` and the original state as the pure successor function's fallback.
  This covers the pure relation and excludes the nondeterministic driver, bookkeeping variable and terminal stutter.
  Sampling or bounded simulation alone would give partial coverage.
* The [TLC comparison](../verification/correspondence/tlc-relation.fnl) explores the generated Init and Next with the state-only VIEW removed so parallel inputs remain distinguishable.
  The observer records the first true guard name and TLC checks determinism.
  The filled DOT nodes give roots and the destination choice identifies each edge's input by position in the domain.
  Project away the previous choice and label, retain actual self-loops and compare sets in both directions.
  Disabled inputs have no edge.
  No implicit temporal stutters enter the graph.
  The observation code trusts the input indexing, guard order, string encoding and TLC 2.19 DOT format.

The baseline has three roots and 51 accepted edges.
Separate temporary Next edits remove the exact-limit add at limit one and admit a zero add there.
Each run must succeed in TLC and yield exactly the specified difference.
A compile failure, unmatched edit or surviving mutant fails the command.

### What carries over to turn

The [TypeScript](../examples/turn/machine.ts), [Fennel](../examples/turn/machine.fnl) and [Hy](../examples/turn/machine.hy) declarations give identical canonical v1 trees after removing only source locations.
Ten [handwritten turn observations](../conformance/observations.py) test decisions including a steering reset after a prior refusal, an aborted reply with calls and a provider error.
These expectations are independent of the reachable queries.

#### Domain and executable behavior

Run `nix develop .#typescript -c make typescript-check CASE=turn` without a solver.
The [turn domain](../examples/turn/domain.fnl) uses limits 1–3 and tool choice absent, `"none"` or `"auto"`.
State fields range over six phases, remaining budget 0–3, both disabled flags, refusals 0–2, an optional cap flag and an optional error string drawn from `"probe"` and the machine's error literals.
There are 40 replies from five stop values, two call flags, two steering flags and error absent or `"probe"`.
Two `polled` choices and one `settled` choice give 43 inputs.

The [bridge](../conformance/bridge.fnl) runs the interpreter on the TypeScript export and compares it with compiled Fennel at all nine initializations and every reachable query.
Absent and `"auto"` yield equal states at each limit, so there are six distinct roots.
The [coverage check](../conformance/ts_coverage.py) independently enumerates the parameter and input sets and requires every input exactly once at each reached state.
Two controls replace a parameter tuple or a disabled query with a duplicate that yields the same result.
Both must fail even though all totals stay the same.
Checked Lua, Python and JavaScript agree with the native result on all 2,288 observations, including 1,935 disabled inputs and 344 accepted transitions.
The [JavaScript driver](../hosts/typescript/replay.cjs) receives declarations and queries without expected outcomes.
It freezes the caller's records, probes `enabled` independently and checks both step APIs for fresh results or matching failures.

Changing only JavaScript to lose the second refusal produces the first mismatch at `post.refusals` on event 1,625.
Initialize with limit two and tool choice `"none"`, send a `"length"` reply with calls, no error and no steering, then settle.
Repeat the same reply.
The expected count is two and the faulty runtime returns one.
The [report](../hosts/typescript/ts_replay.py) reconstructs the shortest discovered prefix, failing input and first difference.

The independent [steering contract](steering-contract.md) applies to 80 JavaScript transitions, including 20 with a prior refusal.
It finds no violations on the original and exactly 20 at `post.refusals` when the TypeScript helper keeps earlier refusals.
TLC still finds all seven state invariants satisfied on the mutant's 53 reachable states.
The larger [steering exploration](steering-contract.md#evidence) also includes limit seven and has its own 5,547 queries, 200 applicable cases and 60 witnesses.

#### Model correspondence

Run `nix develop .#typescript -c make turn-correspondence` separately.
Three local runs on Apple silicon took 7.3, 8.4 and 22.9 seconds from starting the correspondence driver through both model controls.
These times exclude source capture and the separate invariant check on the steering mutant.
The driver generates temporary models from the checked TypeScript export and constructs the native domain separately from the Fennel declaration.

* Quint checks the parameter and input sets, nine initializations and 53 groups of 43 queries.
  These 63 tests compare acceptance, every guard, the count, the first action and all successor fields, including the disabled fallback.
  They exercise the pure definitions and exclude driver stuttering.
* TLC checks the parameter tuples and input tags and fields at each native index before graph comparison.
  The observer compares `(parameter choice, state)` roots and `(pre, input choice, selected action, post)` edges in both directions.
  Projecting away the source node's old choice and label preserves parallel inputs and genuine self-loops.
  All nine initializations and 344 accepted edges match.
  No disabled input contributes an edge.

Both temporary `Next` edits start at limit one with absent tool choice.
Removing choice 6, a `"stop"` reply with no calls, steering or error, must lose exactly its `reply-poll` edge.
Admitting choice 43, `settled`, must add exactly one self-loop with label `none`.
Each control replays the initialization and input against the interpreter.
The driver requires successful tool exits within 300 seconds per invocation, the exact Quint test count, an empty TLC queue and DOT node and edge totals consistent with TLC's report.
The comparison trusts the domain builder, literal encoding, observer instrumentation, DOT decoder, TLC fingerprints, Quint evaluator and the common IR.

#### Application guarantee

The [external application](../hosts/typescript/consumer.cts) type-checks against a generated declaration file and runs on Node with only the built policy.
For callers following the assumptions above, relation equality and the finite invariant checks support deterministic dispatch and the following [state properties](../examples/turn/machine.fnl).

* Budget is nonnegative and every request has positive budget.
* Refusals lie between zero and two, with fewer than two at a request.
  The refusal phase requires disabled tools and a positive refusal count.
* An error is present exactly in the failed phase.
  A cap flag can be present only on failure.

The steering conclusion depends on the independent transition check.
Separate Fennel model runs check simulation, induction and 12-step bounded safety.
The evidence does not verify the host compilers, model emitters, application I/O, ordering of external effects or behavior outside the domain.
The Lean counter result below is specific to the counter.

### Mechanized proofs

`make proofs` uses Lean 4 from the locked Nix input, outside the default shell and production dependencies.
It treats warnings as errors and prints the axioms of each theorem.
[Preservation](../proofs/Preservation.lean) defines a typed integer and Boolean expression fragment, a direct evaluator, a typed stack instruction language and a compiler.
For any expression, total integer field environment and initial stack, execution pushes exactly the evaluated value and preserves the stack underneath.
The example checks the arithmetic part of the counting-mode guard at equality.
Integers are mathematical and fields always exist.
Trust Lean's kernel and the chosen definitions.
There is no verified translation from the repository IR to these terms, or from these instructions to Fennel or Lua.
Options, helpers, effects, overflow and full machine compilation are outside the theorem.

[Counter](../proofs/Counter.lean) separately compares a handwritten room-based step with a sum-based specification for natural counts, limits and add amounts.
It includes the cap boundary, disabled inputs, action tags and notes.
This experiment establishes no property of the Rattle toolchain.

## Rattle feasibility

The [pinned upstream build instructions](https://github.com/anthropics/rattle/blob/3237c1496bb7566637d2bacf51c67d8c984d4e56/rattle/README.md) require x86-64 Linux with AVX2, gcc, Bazelisk, network access and about 10 GB of disk.
Allow 16 GiB RAM for use and 32 GiB plus rustup and four to six hours for bootstrap.
The attempted build stopped before verification on Darwin arm64 with no Bazel or Rattle installed.
The [experimental crate](../proofs/rattle/) and its AnTT tactic are unchecked.
To retry, copy that directory as `rattle/examples/counter` inside the pinned upstream checkout and run `bazel build //examples/counter:counter` from its `rattle` directory after bootstrap.
Inspect generated obligations, including overflow and return goals, before claiming success.

The crate isolates dispatch.
Map counting and stopped to 0 and 1, add, stop and reset to 0, 1 and 2, and the result to zero for disabled or the one-based declaration index.
Pass the remaining room and nonnegative add amount as bytes.
The implementation branches on mode first and the AnTT specification branches on input first.
The tutorial bounds fit in bytes and valid counting states have positive room.
Room calculation, signed negative inputs, optional strings, initialization and successor construction remain outside this projection.
Even a checked dispatch contract would cover one handwritten implementation.

Defer a backend.
The [upstream threat model](https://github.com/anthropics/rattle/blob/3237c1496bb7566637d2bacf51c67d8c984d4e56/rattle/docs/THREAT_MODEL.md) leaves trust in source-to-MIR lowering, AnTT, bootstrap tools, caches and the hardware and Linux model assumptions.
The research preview has known holes.
First reproduce the small contract on a supported host and measure the manual proof work for options and arithmetic before investing in an emitter.

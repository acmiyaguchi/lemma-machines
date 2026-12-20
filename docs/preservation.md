# Semantic preservation

[Milestone 6](https://github.com/acmiyaguchi/lemma-machines/issues/29) compares translations of a fixed, trusted [portable IR](portable-ir.md).
The question is whether each translation preserves decisions, including decisions that leave every invariant true.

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
The [differential runner](../spec/machines/differential.fnl) compares the arguments after the calls, including rejected calls.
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

## Reproduce

```sh
nix develop -c make check
VALIDATE=1 nix develop -c make explore
VALIDATE=1 nix develop -c make explore MACHINE=spec/machines/turn
nix develop -c make correspondence
make proofs
```

### Observed Lua behavior

The [explorer](../spec/machines/explorer.fnl) compares compiled Lua with the independent interpreter before enqueueing successors.
A disagreement includes the shortest discovered prefix (parameter choice followed by input choices), the failing one-based query index and its arguments and first differing value.
An initialization mismatch has an empty prefix.
A state limit, escape, missing roots, invariant failure or overlapping guards precludes a complete result.

| Domain | Parameter tuples | Distinct roots | Reachable states | Queries | Disabled | Accepted |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| [Counter](../spec/machines/tutorial/domain.fnl) | 3 | 3 | 21 | 168 | 117 | 51 |
| [Turn](../spec/machines/turn/domain.fnl) | 9 | 6 | 53 | 2279 | 1935 | 344 |

The [negative controls](../tests/preservation_test.fnl) edit emitted forms after elaboration.
The overlapping swap example isolates runtime priority from the separate determinism check.
An incorrect reset to one at limit two survives all invariants.
After initializing with two and adding two, reset must return count zero.
The validator reports the wrong field even though counting at one is legal.

### Finite model evidence

The [correspondence driver](../scripts/machines/correspondence.fnl) specializes the comparison to limits 1 through 3, adds 0 through 4, reset and stops with absent or manual reason.
The native search must finish and reject overlaps.
Compare all roots and all eight inputs from every reachable state, including disabled ones.
Equality at every root and closure under the same labeled successors rule out both missing and extra reachable edges.

* Quint runs 172 deterministic assertions over the generated pure definitions.
  One checks the parameter and input sets, three check initialization and 168 check acceptance, guard membership and count, selected name and every accepted successor.
  Disabled inputs have zero enabled guards and action label `none`.
  This covers the pure relation and excludes the nondeterministic driver, bookkeeping variable and terminal stutter.
  Sampling or bounded simulation alone would give partial coverage.
* TLC explores the generated Init and Next with the state-only VIEW removed so parallel inputs remain distinguishable.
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
Turn uses the same Lua validator.
Extending this model comparison to turn requires adapting the domain assertions, observation decoder and negative controls.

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

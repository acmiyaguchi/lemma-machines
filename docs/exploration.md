# Finite exploration and replay

Run these from the repository root.
The second command deliberately breaks reset, prints a shortest witness and exits with status 1.
The last command stops before completing the search and also exits with status 1.

```sh
nix develop -c make explore
nix develop -c make explore MUTANT=3
nix develop -c make explore MACHINE=examples/turn
MAX_STATES=3 nix develop -c make explore
```

`MUTANT` counts non-comment rows of the machine's `mutants.tsv` starting at one.
[The driver](../verification/machines/explore.fnl) applies one edit in memory.
It prints a summary and, for a failure with a witness, a [v1 trace](../ir/README.md) after replay through the interpreter and compiled Fennel.

## Search contract

[The domain builder](../verification/domains/domain.fnl) reads the same trusted `domain.fnl` as Quint.
Parameters have explicit choices.
Integer state and input bounds are inclusive.
Booleans and enums take every value, strings use the listed probes, and state string domains also include assigned literals.
An option adds absence to its payload choices.
The `size` field counts the full Cartesian product of state fields, including unreachable combinations.
It holds a Lua integer when the product fits and exact decimal text for larger products such as [five-peer Chord](../examples/chord/README.md).
Each input uses only its own declared fields.
The search tries the Cartesian product of parameter choices, drops tuples rejected by initialization requirements and deduplicates equal initial states.
It reports an incomplete result if there are no valid roots.

[The explorer](../verification/exploration/explorer.fnl) keys states by canonical encodings of the declared fields in order.
No identity depends on the incoming action, the field insertion order or the parameter tuple.
Absent and present false have distinct option slots.
A FIFO queue expands every input at each state.
The first predecessor and input are retained once per discovered state.
Every accepted step costs one, so every state at distance *d* is discovered before expansion at distance *d + 1*.
Following predecessors back to an initial tuple gives a shortest witness within the specified domain.
Multiple shortest paths can exist.

A disabled input contributes no edge.
A terminal has no enabled input in this domain.
An accepted self-loop counts as an edge.
A second enabled action is an overlap, witnessed by including the triggering input and the actual first-match successor.
The explorer checks invariants and domain membership on initialization and discovery.
If a successor violates both, the invariant is reported first.
An escape stops search even when the invariants still hold.
A state cap stops discovery before exceeding the cap.
Only a nonempty search that drains its queue without failure reports `complete? true`.
Counts on a stopped search are partial.

## Independent checks

For each tutorial limit L there are L counting states, 2L stops with an absent or manual note, and one stop from hitting the limit.
Each counting state accepts four add amounts and two stop inputs.
Each stopped state accepts only reset.
Summing over limits 1 through 3 gives 21 states, 51 accepted edges and 117 disabled choices among 168 offers.
The reset mutant needs two steps because initialization never sets a note.
[Tests](../verification/exploration/explorer_test.fnl) check these counts, a single-input terminal, overlap, state caps, a domain escape and rejection of a deliberately corrupted witness.

The native search uses Lua evaluation and the shared elaborator.
It cannot establish compiler correctness or mathematical integer behavior.
Keep the independent handwritten observations, Quint model conformance and Apalache induction over all invariant states, including unreachable ones.

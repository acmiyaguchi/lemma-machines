# Worked examples

The [budget](budget/policy.fnl) is the smallest policy, and the [main page](../README.md#a-machine) walks through it.
Start with the [capped counter](counter/README.md) or the [turn policy](turn/README.md) to compare declarations across three hosts.
Run `nix develop -c make examples EXAMPLE=turn` to check the steering rule on compiled and interpreted transitions.

The [job runner](job-runner/machine.fnl) is a larger policy with bounded retries, leases and a circuit breaker.
Check its model with `nix develop -c make models MACHINES=examples/job-runner`.

The [batch run](batch/README.md) checks a shipped policy together with the runtime that calls it.
The [approval gate](approval/README.md) decides which tool calls run, in all three languages.
The [session mailbox](mailbox/README.md) uses records and queues that have no limit in production.

## Five offline search examples

Run from the repository root with Nix flakes enabled.

```sh
nix develop -c make examples
nix develop -c make examples EXAMPLE=commit
nix develop -c make examples EXAMPLE=chord
SHOW_TRACE=1 nix develop -c make examples EXAMPLE=paxos
RENDER=1 nix develop -c make examples EXAMPLE=queens
RENDER=1 nix develop -c make examples EXAMPLE=klotski
nix develop -c make examples-tlc
nix develop .#alloy -c make chord-alloy
```

The first command runs all five local examples and negative controls without a solver or network.
`make check` includes this suite.
`RENDER` prints the sorted queen placements or every board in the shortest Klotski path.
`SHOW_TRACE` prints one canonical [version 1 trace](../ir/README.md) per replay.
`SHOW_SOURCE=1` prints the generated Fennel declarations and domain tables, including the faulty variants.

`examples-tlc` also needs curl and sha256sum or shasum.
It downloads five specifications from [tlaplus/examples at 59fd4c8](https://github.com/tlaplus/examples/tree/59fd4c8af32d7e4d6787a5547a8955a0e0aa893e/specifications), verifies [their checksums](reference/fetch.sh) and runs TLC in a temporary directory.
Set `TLA_EXAMPLES` to a directory containing the five files by basename to reuse them offline.
Missing files are fetched into that directory.
The [driver](reference/check.sh) fails on a bad checksum, a failed model check or unequal projections.
The [Chord comparison](chord/README.md#alloy-comparison) uses a separate shell for Alloy and checks a different set of observations.

## What the counts mean

| Example | Local states | Local CPU | Upstream TLC states | TLC elapsed |
|---|---:|---:|---:|---:|
| Queens, N=4 and N=8 | 17 and 2,057 prefixes | 0.857 s | 785 worklists at N=4 | 1 s |
| Two-phase commit | 56 | 0.091 s | 56 | 1 s |
| Klotski | 24,048 discovered through first goal | 4.694 s | 4 sample positions | 1 s |
| Single-decree Paxos | 3,921 | 1.315 s | 3,921 | 6 s |
| [Chord](chord/README.md) | 2,577 and 17,851 corrected states, two partial original searches | 4.605 s | See Alloy comparison | — |

One macOS run with the pinned tools and one TLC worker supplied these timings.
Local CPU time includes compilation, search, checks, mutant search and replay.
TLC reports elapsed time to whole seconds for the reference calculation only.
The workloads differ, especially for Queens and Klotski.
Only the fixed bounds below were checked.

## Execution and replay

Each problem is a declaration in [`problems/`](problems/queens.fnl) that uses constants, ranges and arrays.
The file with the same name in this directory holds its search and checks, and changes the declaration to plant a fault or pick another size.
A [coverage test](../hosts/fennel/tests/coverage_test.fnl) requires every form of the language to appear in some example.
A tag names a complete choice, including the participant, value or direction where relevant.
The bounds are built beside the fields and expanded by the [domain library](../verification/domains/domain.fnl).
These examples use a single initial state and byte-sized nonnegative field values.
A fixed-order byte string keys the state, except where Klotski quotients out interchangeable pieces.

The search uses the compiled enabled query and step in a FIFO traversal.
It checks every offered input for ambiguity and every accepted successor for domain membership.
A node records the first predecessor and input for its key.
For a witness the runner serializes the observations, reads the trace back, reconstructs the path from its input tags and state slots, and runs [the M0 replay checker](../verification/exploration/explorer.fnl).
Both compiled and interpreted execution must reproduce the snapshots.
The regenerated trace must be byte-identical, including enabled names and selected actions.
Agreement on a faulty variant demonstrates that the defect is in the shared policy.
The separate property checks detect that defect.

### M1 · [N-Queens](problems/queens.fnl)

The state stores a prefix length from 0 through N and one column per row, with zero for unused rows.
Each of N inputs proposes a column for the next row.
The guard excludes columns already taken and both diagonal offsets.
An independent checker scans occupied columns, row-plus-column and row-minus-column keys and verifies the prefix and empty suffix.
The faulty guard drops one diagonal and admits `1234` at N=4.

[Queens.tla](https://github.com/tlaplus/examples/blob/59fd4c8af32d7e4d6787a5547a8955a0e0aa893e/specifications/N-Queens/Queens.tla) stores an entire worklist and accumulated solutions in each state.
The local queue takes the place of that worklist, expanding one prefix and enqueuing its valid children.
Completed boards go into a set.
The [TLC observer](reference/Boards.tla) emits every completed board when the reference worklist empties.
Exact set comparison gives `2413` and `3142`.
The local N=8 check finds 92 distinct boards with rotations and reflections counted separately.

### M2 · [Two-phase commit](problems/commit.fnl)

One coordinator and two participants use the [TwoPhase](https://github.com/tlaplus/examples/blob/59fd4c8af32d7e4d6787a5547a8955a0e0aa893e/specifications/transaction_commit/TwoPhase.tla) actions.
Participant codes 0–3 mean working, prepared, committed and aborted.
The coordinator uses 0, 2 and 3 for undecided, committed and aborted.
Two bits per participant record that a prepare was sent and received.
The persistent decision message is recoverable from the coordinator state.
Each of the 12 inputs selects a specific local decision, coordinator action or message delivery, including redelivery.

[Projection](reference/Decisions.tla) drops the coordinator and messages and encodes the participant pair as four times the first code plus the second.
All 12 reachable pairs agree with TLC.
Each local edge must stutter or implement a legal [TCommit](https://github.com/tlaplus/examples/blob/59fd4c8af32d7e4d6787a5547a8955a0e0aa893e/specifications/transaction_commit/TCommit.tla) transition.
Checks exclude mixed final decisions and require both prepare messages before any commit.
After both prepares are delivered, suppressing the coordinator's decision leaves only stuttering transitions.
That waiting execution is a progress limitation even though safety holds.

The mutant permits commitment with one prepare.
Participant 1 declines, participant 2 prepares, the coordinator receives that prepare and commits, and participant 2 receives commit.
The two final decisions conflict.

### M3 · [Klotski](problems/klotski.fnl)

The ten pieces begin in the [SlidingPuzzles](https://github.com/tlaplus/examples/blob/59fd4c8af32d7e4d6787a5547a8955a0e0aa893e/specifications/SlidingPuzzles/SlidingPuzzles.tla) layout.
Each anchor lies in 0 through 4 minus its width horizontally and 0 through 5 minus its height vertically.
The 40 input tags each translate one rectangle by one orthogonal cell.
A separate cell raster checks bounds and overlap, verifies the starting layout and preserves the fixed piece shapes by construction.
The path also checks that the total absolute change across all coordinates is one per edge.
Ignoring collision between the left vertical domino and the large square lets piece 3 slide right into the square in one move.

The visited key sorts the anchors of the four vertical dominoes and the four singletons within their respective groups.
Relabeling either group preserves legal translations and the goal.
Each retained representative has a concrete predecessor, so replay never swaps piece labels.
The first dequeued goal has the large square at zero-based anchor (1, 3), where the upstream negative goal predicate fails.
FIFO expansion with unit cost exhausts all smaller depths first.
The minimum is **116 one-cell moves**, yielding 117 rendered boards.
A convention that counts several cells in one slide measures something different.

The runner emits a temporary TLA+ module for positions after 0, 39, 79 and 115 moves.
It checks equality with the upstream initial layout and exact set equality between compiled successors and the union of upstream `update` results over both empty cells.
TLC checks these four local comparisons.
The minimality argument comes from local breadth-first search.

### M4 · [Single-decree Paxos](problems/paxos.fnl)

The [reference run](reference/run.sh) restricts [Paxos.tla](https://github.com/tlaplus/examples/blob/59fd4c8af32d7e4d6787a5547a8955a0e0aa893e/specifications/Paxos/Paxos.tla) to ballots 0 and 1 and uses -1 for None.
It keeps the upstream transitions and vote definition and omits the proof suffix beginning at the Voting instance.
Acceptors are 1–3, values are 0 and 1, and all three pairs and the triple are quorums.

Local ballot and value codes are one-based, reserving zero for absence.
The 30 tags schedule both requests, six replies, sixteen quorum/value proposals and six acceptances.
Permanent slots record each 1a, each 1b snapshot, one 2a value per ballot and one 2b value per acceptor and ballot.
A reply code of 1 means no prior vote and 2 or 3 carries the earlier value.
The first ballot can report no earlier vote.
A second-ballot reply can report only the first ballot, so every nonempty prior vote in its quorum must match the proposed value.
Messages persist for delayed and reordered delivery.
Duplicate sends can stutter.
Every edge checks promises never decrease, occupied message slots never change and a chosen value stays chosen.

An independent observer counts acceptors voting for each value at each ballot and requires at least two for a choice.
[The TLC projection](reference/Votes.tla) uses quorum membership instead.
Six base-three digits encode absent or either value at each ballot and acceptor, followed by two choice bits weighted 729 and 1458.
All 169 distinct projections agree.
No reachable state chooses both values.
The mutant ignores the earlier vote reported to the higher proposer.
A delayed first-ballot acceptance completes one majority, then the higher ballot completes an opposing majority.
The conflicting trace takes 12 steps.

### [Chord ring maintenance](chord/README.md)

The [compiled peer operations](chord/machine.fnl) reproduce a published split into two rings and explore two sizes of the corrected protocol.
An [independent graph check](chord/contract.fnl) follows the first live successor, including stale lists after a failure.
The [scheduler](chord/network.fnl) produces a replayable trace with a join, delayed deliveries, a failure and two maintenance rounds.

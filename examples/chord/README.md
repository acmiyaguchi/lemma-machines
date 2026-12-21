# Chord ring maintenance

A member can retain a live successor and still lose contact with the rest of the network.
[The original protocol](original.fnl) reproduces the two-ring failure in [Pamela Zave's Figure 8](https://pamelazave.com/chord-ccr.pdf).
For the [corrected protocol](corrected.fnl), [an independent graph walk](contract.fnl) finds one ordered ring reachable from every member in all 2,577 four-peer states and all 17,851 five-peer states reached from the starts below.

## Run it

From the repository root, run the offline checks, capture the scheduled execution and replay it in a fresh process.

```sh
work=$(mktemp -d)
CHORD_TRACE="$work/network.trace" nix develop -c make examples EXAMPLE=chord
CHORD_REPLAY="$work/network.trace" nix develop -c make examples EXAMPLE=chord
nix develop -c make test TESTS=examples/chord/chord_test.fnl
```

The first command after `mktemp` also runs the published sequence and the four graph searches.
Set `SHOW_SOURCE=1` to see the Fennel declarations and their domain tables.
Set `SHOW_TRACE=1` to print every replayed [v1 trace](../../ir/README.md).
The [driver](main.fnl) is part of `make check`.
The separate [Alloy comparison](#alloy-comparison) needs the optional Nix shell.

## What a step means

Both protocols are ordinary `defmachine` files that use [fixed ranges and arrays](../../docs/machine-language.md#fixed-ranges).
Each peer has a list in `succ`, a predecessor in `pred` and an input for every operation.
[The loader](machine.fnl) changes one constant to select a variant and gives each field's bounds to [the shared domain builder](../../verification/domains/domain.fnl).
The network is one sequential state machine.
It models ring maintenance only, omitting fingers, routed lookup, keys and storage.

Identifiers are 1 through `N` in clockwise order with wraparound.
Zero denotes absence.
The open interval from an ID to itself includes all other IDs.
Each peer has a predecessor and `r` successor slots in priority order.
The first is called the head, and the second and third the backup and the tail.
A nonzero head denotes membership.
A pointer may refer to a failed peer.
An observer follows the first live entry, even before the owner repairs a dead head.

| Variant | N | r | Initial live IDs | Pending work | Input tags |
| --- | ---: | ---: | --- | --- | ---: |
| Original, published start | 4 | 2 | 1, pointing to itself with no predecessor or backup | One notification in the network | 36 |
| Original, first snapshot | 4 | 2 | 1, 3 | Same | 36 |
| Corrected, smaller check | 4 | 2 | 1, 3, 4 | One slot per peer | 28 |
| Corrected, reference size | 5 | 3 | 1, 3, 4, 5 | One slot per peer | 40 |

All nonsingleton starts use the preceding live ID as predecessor and the next `r` live IDs clockwise as successors.
All pending slots start empty.
One tag selects the operation, the peer `i` and, for joins, the contact `j`.
Reads within an operation see one snapshot.
A query and its answer or accurate timeout form one atomic step.
A failure erases the failing member's own state, leaving other pointers intact.
IDs can rejoin, and old references may then point to a new incarnation.
There are no false failure detections or arbitrary message contents.
For a join, `i` must be absent and lie strictly between live `j` and its head.

| Input | Original | Corrected |
| --- | --- | --- |
| `join-i-via-j` | Require a live head and copy only that head | Copy the whole list and record `j` as predecessor |
| `stabilize-i` | Query the live head, adopt its closer live predecessor if available and queue a notification to the chosen head | From idle, refresh the list and save a closer candidate for a second query or notify the head |
| `follow-i` | Unused | Query the candidate, adopt it and its list if live, then notify the resulting head |
| `notify-i` | In `Notified` a live receiver adopts the sender if its predecessor is absent or the sender is closer | In `Rectify` adopt a closer sender or replace a dead predecessor, then clear the slot |
| `fail-i` | Require distinct head and backup at `i` and a live alternative for each reference to `i`, following `MemberCanFail` | Require a live entry in every surviving list and protect the last `r + 1` principal members |
| `reconcile-i` | Copy the live head's head to the backup unless this repeats a head other than the owner | Included in list refresh |
| `update-i` | Promote the backup after a dead head and clear the backup | Included in timeout handling |
| `flush-i` | Clear a dead predecessor | Handled by `Rectify` |

Original `sender` and `target` range over `0..N`.
Only one stabilization may await delivery, but other operations can interleave and delivery can find a dead receiver.
The original search omits ineffective repairs and null events.
The corrected mailbox for each peer (`mail1`, `mail2`, …) uses 0 for idle, `1..N` for a sender awaiting rectification, and `N+1..2N` for a saved candidate awaiting the second query.
On a successful query the stabilizing member prepends the queried ID to its returned list and truncates to `r`.
If a saved candidate has died, the member keeps its refreshed list.
If the first query times out, the member drops the dead head, shifts the list, pads it with the ID after the old tail and notifies the new head.
A new notification may replace pending work at its receiver, as in the corrected Alloy model.

## The split

The [published sequence](traces/history.fnl) follows `CounterAtMostOneRing` in [chordfull.als](https://pamelazave.com/chordfull.als).
Rotate the figure's IDs 25, 31, 60, 19 to 1, 2, 3, 4, preserving circular order.
Start with the singleton.

```text
join-3-via-1 stabilize-3 notify-1 stabilize-1 notify-3 reconcile-1 reconcile-3
join-2-via-1 stabilize-2 notify-3 stabilize-1 notify-2
join-4-via-3 stabilize-4 notify-1 stabilize-3 notify-4
fail-2 fail-4
update-1 update-3
```

| After event | Live successor lists | Rings under first-live selection |
| ---: | --- | --- |
| 0 | `1 → [1, –]` | `1 → 1` |
| 7 | `1 → [3, 1]`, `3 → [1, 3]` | `1 → 3 → 1` |
| 17 | `1 → [2, 1]`, `2 → [3, –]`, `3 → [4, 3]`, `4 → [1, –]` | `1 → 2 → 3 → 4 → 1` |
| 19 | `1 → [2, 1]`, `3 → [4, 3]` | `1 → 1` and `3 → 3` |
| 21 | `1 → [1, –]`, `3 → [3, –]` | `1 → 1` and `3 → 3` |

The old members kept themselves as backups when adopting the newcomers.
Each failure therefore passed the original live-alternative test.
The split is visible on the second failure, before the explicit promotions.
[Replay](traces/history.fnl) requires two cycles in both the compiled and independently interpreted results and compares every intermediate state.
This failing original is a permanent negative control.

### Shortest witnesses

The [FIFO search](../../verification/exploration/search.fnl) assigns unit cost to every accepted input, including delivery.
It keys on every state field, including pending work, and keeps the first path to each distinct state.
It records the first state with more than one cycle and continues to the first such state with an empty channel.
The last examined state is never expanded.
Consequently these are **partial** searches, and the queue contains states the observer never examined.

| Start | Discovered | Examined | Input queries | First split | First drained split | CPU |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Singleton | 44,088 | 27,955 | 1,006,344 | 14 | 15 | 1.147 s |
| Two members | 32,461 | 20,318 | 731,412 | 11 | 12 | 0.811 s |

These are the two shortest drained traces from those respective starts.

```text
join-2-via-1 join-3-via-1 stabilize-3 notify-1 stabilize-2 fail-2 join-2-via-1
notify-3 stabilize-1 notify-3 reconcile-3 stabilize-1 notify-2 reconcile-2 fail-1

join-2-via-1 join-4-via-3 stabilize-2 notify-3 stabilize-1 fail-2
notify-2 stabilize-4 notify-1 stabilize-3 fail-4 notify-4
```

Omitting `notify-2` immediately before `reconcile-2` gives the 14-event witness.
Omitting the final `notify-4` gives the 11-event witness.
The singleton route reuses ID 2 before delivering an old notification to 3.
All four witnesses replay on both backends.
Minimality applies only to the two split predicates at these starts with four IDs, two successor slots and one outstanding notification.
It says nothing about the earliest violation of a different property or an unbounded transport.

## Corrected safety

A principal is a **live** ID skipped by no adjacent pair of any extended list `[owner, head, backup, …]`.
The [corrected invariant](https://pamelazave.com/TSE_Chord_final.pdf) requires a live successor somewhere in every list and at least `r + 1` principals.
At `N = r + 2`, a failure is permitted only if every other ID is already a live principal and every survivor retains a live successor.
This is the reference failure assumption specialized to these sizes.
It constrains the environment and requires global knowledge.
An ordinary peer need not compute the principal set when performing maintenance.

The original two-member snapshot already violates the corrected minimum of three principals for `r = 2`.
In addition, corrected stabilization refreshes the whole list, including when the peer adopts a closer successor.
An extended list with the owner again at the end would traverse the whole circle.
The principal condition rules out such a repeated owner, and the failure precondition rules out shrinking to the original two survivors.
The original negative control and the corrected searches therefore have different initial assumptions.

[The observer](contract.fnl) uses only snapshots.
It finds the first live successor for each member, follows those links to identify cycle vertices, counts disjoint cycles and compares ring successors with sorted ID order including wraparound.
It follows each off-ring peer far enough to reach a cycle or encounter a missing link.
Separately it enumerates open gaps between all adjacent extended-list entries using modular distance and excludes skipped live IDs from the principal count.
It also checks that each extended list traverses less than one full revolution, ruling out duplicates and out-of-order entries.
[Handwritten controls](chord_test.fnl) include disjoint cycles, a reversed ring, a detached peer and a damaged backup list with a healthy ring.

| N | r | Reachable states | Accepted edges | Input queries | Longest shortest repair | CPU |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 4 | 2 | 2,577 | 12,224 | 72,156 | 10 | 0.113 s |
| 5 | 3 | 17,851 | 103,210 | 714,040 | 13 | 1.382 s |

Both corrected searches exhausted their queues without a depth cap.
Every reachable state satisfied the invariant, the list checks and the ring checks.
The full five-peer domain contains `6^20 × 11^5 = 588,827,972,930,582,347,776` candidate tuples, most of which are unreachable.
The checks cover compiled steps from the listed starts, with interpreter comparisons on the selected traces.
These results leave other starts, larger rings and compiler correctness open.

The tables give CPU time for the individual searches on one Apple silicon macOS run with Nix.
The entire offline example took 4.605 CPU seconds including compilation, checks, scheduling and replay.

## Delivery and recovery

The [scheduler](network.fnl) advances an integer clock.
It invokes the compiled policy for each transition and schedules changed pending work three ticks later.
At a shared tick it delivers due work in ID order before processing the external input.
A saved closer candidate becomes `follow-i`, and a saved notification becomes `notify-i`.
Waiting costs clock ticks but emits no transition.
The trace stores ordered policy observations, including the pending work in each snapshot.
Tick numbers belong to the test schedule and can be regenerated from it.

| Tick | Operation | Observation |
| ---: | --- | --- |
| 0 | `join-2-via-1` | Peer 2 joins as an appendage |
| 1, 2 | `stabilize-2`, `stabilize-4` | Two notifications await delivery |
| 4, 5 | `notify-3`, `notify-5` | Peer 3 learns of 2 |
| 6, 9 | `stabilize-1`, `follow-1` | Peer 1 saves 2, then adopts it |
| 10 | `stabilize-5` | Peer 5 copies a list containing 2 and schedules delivery to 1 |
| 12 | `notify-2`, `fail-2` | Churn stops while the message for 1 is pending |
| 13 | `notify-1` | The delayed message arrives |
| 14–45 | Two rounds over 1, 3, 4, 5 | Ideal at tick 38, remaining operations drained by tick 45 |

For replay, the [shared code](../../verification/replay/trace.fnl) reads the file without running the scheduler, reconstructs choices and calls the [differential checker](../../verification/exploration/explorer.fnl).
Every pre-state, enabled set, selected action and post-state must survive byte-identical re-encoding.
A test changes just the selected action and requires replay to fail.

An ideal ring contains every member, with exact clockwise successor lists and matching predecessors.
After the last failure this schedule drains existing work, visits each live peer in ID order and delivers its pending work before the next peer starts.
It reaches the ideal ring in this 27-operation run.
A separate reverse breadth-first search starts at all ideal states with idle slots and follows only maintenance edges backwards.
It reaches every corrected state, establishing the **existence** of a repair path after churn stops.
The repair column reports the maximum of the shortest such path lengths, in atomic operations.
Neither result guarantees convergence for every execution.
A general progress argument would need continued turns for every live peer, completion of pending queries and notifications without indefinite replacement, accurate failure detection and an end to churn.
Safety required no fairness.

## Convergence after churn

Run `nix develop -c make chord-progress` to compare the [native progress checker](../../verification/exploration/progress.fnl) and [TLC](../../verification/tla/progress.fnl).
The [Fennel specification](progress.fnl) requires the topology to eventually stay ideal.
Pending work is allowed in an ideal topology.

Strong fairness for every maintenance tag still permits an infinite failure to converge.
From the four-peer start, perform `join-2-via-1` once and repeat this loop.

```text
stabilize-2 stabilize-1 notify-3 stabilize-3 notify-4 stabilize-4 notify-1
```

Peer 2 writes its ID into mailbox 3 and peer 1 immediately overwrites it.
Every repeatedly enabled maintenance tag runs, but peer 2 remains off the ring.
The [test](progress_test.fnl) checks the mailbox values, exact loop closure and replay.
The [delivery observer](delivery.fnl) identifies one notification by its issuing step in a corrected-machine replay.
A later send to the same receiver replaces the obligation even if the sender ID is unchanged.
A receiver failure cancels it, while a sender failure leaves it pending.
Only a matching delivery before replacement or cancellation satisfies the obligation.
This trace observation distinguishes individual messages without assuming reliable delivery.
Both sizes have a fair counterexample.
The native search considers all reachable starts and the negative TLC run starts immediately after the join.

For the positive check, start at any reachable snapshot and stop all joins and failures.
Drain enabled follow-ups in ascending ID order before notifications in ascending ID order, reconsidering priority after every step.
When no work remains, stabilize the next live peer in cyclic ID order, starting at the lowest live ID.
Both checkers establish eventual permanent ideality from all 2,577 four-peer and 17,851 five-peer starts under this policy.
This [scheduler](../../docs/progress.md) runs independently of the earlier three-tick demonstration.

## Alloy comparison

```sh
nix develop .#alloy -c make chord-alloy
```

The [reference driver](reference.sh) fetches the two models and Alloy 6.2.0 from the pinned URLs, verifies every SHA-256 digest and runs SAT4J on temporary copies.
Optionally set `CHORD_CACHE` to a directory outside the checkout to retain verified downloads and reuse them offline.
The driver checks for every expected positive and negative result and fails on a timeout, missing command or changed checksum.
One cached run took 23.563 seconds elapsed, with all 60 commands finishing within the 180-second limit for each model file.

[The comparison generator](alloy.fnl) appends observations from compiled traces to each model.
It preserves the author's transition facts and predicates.
For `correctChord.als` it first renames four primed variables because Alloy 6 reserves the prime token.
The driver also checks the digest of this compatibility edit.

- **Original.** Alloy accepts all 21 published operations and both drained shortest traces with four ordered nodes, two successor slots, one event per operation and one more time than events.
  Each check fixes the actor, event kind, notification cause, predecessor and successor relations, live links and structural verdicts.
  The original facts require a notification for each stabilization, so pending prefixes are checked locally.
  At a separate one-step bound the actual last update is satisfiable and a fabricated promotion to peer 1 by peer 3 is unsatisfiable.
- **Corrected.** Each of the 27 operations is checked separately with five nodes, three successor slots, base size four, at most six successor-list objects and exactly two times and two network states.
  The comparison fixes the pre-state, selected peer and operation and tests the observed post-state and its negation.
  It compares membership, lists by value, predecessors, statuses, saved IDs, best successors, principals, ring properties and ideality.
  All 27 observed outcomes are satisfiable and all 27 differing outcomes are unsatisfiable.
  Failing a principal in the initial four-member ring is also unsatisfiable.

These are trace comparisons under matching bounds.
The local four-peer corrected search uses the same rules at `r = 2`, outside the fixed three-slot reference.
On a timeout the local machine follows the Alloy transition that shifts and notifies, while the paper's pseudocode calls for another stabilization query.
It uses circular increment for padding, including the wrap from `N` to 1.
The Alloy expression `ring/next` has no result at the greatest ID.
The compared timeout pads 4 to 5, and a separate local test exercises wraparound.

## Reference versions

| Source | SHA-256 |
| --- | --- |
| [Zave, ACM CCR 42(2), 2012, Figure 8](https://pamelazave.com/chord-ccr.pdf) | `0cb141d022faa1767c637cb724c549ac3dd008bb2e99ae78aac51070000c1a7a` |
| [Original model](https://pamelazave.com/chordfull.als) | `43fa32f9f7bcbea2ec6b1f583321688cececf384bf3f4a15e23199bc9d30f2c5` |
| [Zave, IEEE TSE 43(12), 2017, DOI 10.1109/TSE.2017.2655056](https://pamelazave.com/TSE_Chord_final.pdf) | `957ef2cd0963aa07d18a7c2683f2603eacfe4d7cb46b27004dd3c0210072b935` |
| [Corrected model](https://pamelazave.com/correctChord.als) | `7f96a30b0e584bc6bee6c3b94db42f5907f356a24202ef8c5f4851ee0aa396a8` |
| [Author's page with the section VI-B erratum](https://pamelazave.com/chord.html) | `7cdfbea75a4b72737bb8a2f30cba58dba5ffe704514ef349bc3ae61ebb13f4a7` |
| [Alloy distribution 6.2.0](https://repo.maven.apache.org/maven2/org/alloytools/org.alloytools.alloy.dist/6.2.0/org.alloytools.alloy.dist-6.2.0.jar) | `6037cbeee0e8423c1c468447ed10f5fcf2f2743a2ffc39cb1c81f2905c0fdb9d` |

The erratum corrects the proof that the invariant implies ordered successor lists in section VI-B.
In a hypothetical out-of-order segment, neither endpoint can be principal once duplicates are excluded.
Fitting the required `r + 1` principals inside would require at least `r + 3` positions in a list with only `r + 1`.
The protocol operations are unchanged.

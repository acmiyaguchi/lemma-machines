# Checking eventual stability

For typed properties over general machine fields, use the [verification grammar](verification-grammar.md).
This guide covers the separate API for host-language observers.

A [Fennel progress specification](../examples/chord/progress.fnl) pairs a finite example machine with a goal and a scheduling policy.
The question is whether every allowed execution eventually stays in states satisfying the goal, written `<>[]Goal` in TLA+.
The goal can become false again during repair.
A cycle that keeps returning to a bad state refutes the property, even if the cycle visits good states too.

## Fennel

This example checks corrected four-peer Chord after joins and failures stop.

```fennel
(local chord (require :examples.chord.machine))
(local contract (require :examples.chord.progress))
(local topology (require :examples.chord.contract))
(local progress (require :verification.exploration.progress))

(local machine (chord.corrected 2))
(local churn (. (contract.spec 2 false) :exclude))
(local fair
  {:exclude churn
   :eventually-always (fn [s] (. (topology.inspect s 4 2) :ideal))
   :fairness :strong})

(local hit (assert (progress.check (progress.graph machine fair))))
(print hit.path.depth (table.concat hit.loop " "))

(local serialized
  {:exclude churn
   :eventually-always fair.eventually-always
   :fairness :none
   :scheduler {:drain [:follow-1 :follow-2 :follow-3 :follow-4
                       :notify-1 :notify-2 :notify-3 :notify-4]
               :round-robin [:stabilize-1 :stabilize-2 :stabilize-3 :stabilize-4]}})
(assert (not (progress.check (progress.graph machine serialized))))
```

The [builder](../verification/exploration/progress.fnl) uses the [example explorer](../verification/exploration/search.fnl) with nullary initialization, payload-free input tags and integer state fields in 0 through 255.
Supply a pure boolean snapshot predicate for `:eventually-always`.
The predicate runs during graph construction and stays outside the portable v1 machine and trace formats.

1. Explore the unrestricted machine from its initial state.
   Every reachable state becomes a possible start for the suffix, including states with pending work.
2. Remove the tags in `:exclude` for the entire suffix.
   Without a scheduler, every other enabled tag is a possible next step.
3. With a scheduler, take the first enabled tag in `:drain` before considering a turn.
   Otherwise scan `:round-robin` cyclically from the current cursor, skipping disabled tags.
   Advance the cursor past the selected turn and keep it fixed during draining.
   The cursor starts at the first turn for every suffix root.
   The three lists must partition the input tags.
4. Require continued steps when possible and let a deadlock repeat its last state forever.
   With `:fairness :none` there are no additional constraints.
   With `:fairness :strong`, each tag enabled infinitely often must occur infinitely often.
   The obligation applies to each tag after scheduling, so replacing a mailbox value can still starve an individual message.

## Finite representation and checks

The graph is an in-memory representation shared by the two checkers.
Each vertex represents a reachable pair of machine snapshot and scheduler cursor.
For example, a vertex can have these fields.

```fennel
{:path node :cursor 1 :goal false
 :edges [{:tag :stabilize-2 :to 7} {:tag :notify-3 :to 12}]}
```

The graph also records the root indices and fairness mode.
The path links back to initialization for replay.
The [native checker](../verification/exploration/progress.fnl) searches strongly connected components containing a bad state.
If a tag is enabled in a component but has no internal edge, a strongly fair loop must avoid every vertex enabling it.
The checker removes those vertices and repeats the component search.
Otherwise it connects representative edges inside the component to produce a closed walk visiting a bad state and taking every required tag.
A bad deadlock gives a terminal witness with an empty loop.
A successful check returns nil.
A failure returns the prefix endpoint `:path`, repeating input tags `:loop` and flag `:terminal`.
Replay the prefix and one loop as an ordinary trace, retaining the loop boundary separately.

The [TLA+ adapter](../verification/tla/progress.fnl) translates graph edges to `Next`, emits weak fairness for continued steps, and adds strong fairness for each tag when requested.
A toggling bit makes self-loops visible as steps and the last tag distinguishes operations sharing a successor.
TLC checks `<>[]Goal` independently of the native component algorithm.
Both checks trust the same compiled transitions, scheduler and goal labels.
Neither verifies compilation or establishes a result for larger domains.

Run `nix develop -c make chord-progress` for [the two Chord cases](../examples/chord/README.md#convergence-after-churn).

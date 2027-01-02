# Research journal

## 2026-12-21 — Do queues cost anything at run time?

We rewrote the [session mailbox](../examples/mailbox/README.md) from [fen](https://github.com/acmiyaguchi/fen/blob/b90274de/packages/core/src/fen/core/tasks/machine.fnl), which has two queues of lines and a queue of jobs.
The native search found 4,332 reachable states with up to two items in each queue, and TLC found the same number.
Apalache found no violation within four steps.
Induction was not practical, because the domain has 147 million typed states.

In a separate comparison over those states, fen's module and the generated Lua gave the same state and outputs for all 168,987 calls.
That comparison leaves out fen's notices of queue lengths and its spawn and cleanup requests, which the runtime can derive from the other outputs.

The generated step was faster than the handwritten one for each of the twelve calls we timed.

| Call | Lines waiting | Handwritten | Generated |
| --- | --- | --- | --- |
| `cancel` | 2 | 1.4 µs, 1.1 kB | 0.7 µs, 0.7 kB |
| `offer` | 2 | 2.4 µs, 1.7 kB | 2.1 µs, 1.7 kB |
| `take` | 2 | 2.2 µs, 1.5 kB | 1.2 µs, 0.9 kB |
| `cancel` | 200 | 8.3 µs, 5.2 kB | 0.7 µs, 0.7 kB |
| `offer` | 200 | 9.2 µs, 5.7 kB | 5.1 µs, 5.8 kB |
| `take` | 200 | 10.4 µs, 5.5 kB | 4.1 µs, 4.9 kB |

The handwritten module copies every queue on each call, while the generated code copies only the one that changes.
Part of the difference is that the handwritten one also builds the notices and keeps the text of each line.
These are single runs on one machine with Lua 5.4.

## 2026-12-21 — Can a machine replace a Quint model?

We rebuilt the parallel-run policy from [fen](https://github.com/acmiyaguchi/fen/tree/b90274de/spec/core/batch), which has a Fennel module, a Quint copy, a Quint model of the runtime and a test that ties the copies together.
The [batch example](../examples/batch/README.md) has one policy to ship and one [closed system](../verification/fixtures/batch-system/system.fnl) for the runtime and the laws.
Every step of that system is checked against the shipped policy.

The native check covered all 5,014 reachable states for up to three tasks.
In a separate comparison, fen's own module agreed with the new policy on the same 6,476 calls and refused the same 18,857 invalid ones.
Apalache also found no violation within ten steps, which is the bound fen uses.
The laws are not inductive on their own, because they allow unreachable states such as a finished task beyond the last one.

This replaces the hand-copied model for a policy of this shape.
It does not cover fen's models that use sets, maps or unbounded lists.

## 2026-12-21 — What did random machines and large ones find?

A [random test](../hosts/fennel/tests/random_test.fnl) compares generated machines with an evaluator that shares no code with the elaborator.
It found no disagreement in the shipped rewrites and catches all six faults we planted.

Copying each `let` value to its uses made chains of names exponential.
Twenty names in a chain never finished compiling, and now take 0.2 µs per step.
Each backend evaluates a repeated value once, and the checked macro does so only when it is needed.
Arrays longer than about 100 elements exceeded Lua's register limit, and 500 now compile.

## 2026-12-21 — Why was induction slow?

The [job runner](../examples/job-runner/machine.fnl) took 53 seconds to prove inductive, against 9 for turn and 2 for the counter.
The model described typed states as one mapped product of every field's values.
The job runner has 31,104 combinations, and the time was consistent with Apalache building that set.

Stating the same assumption field by field reduced the check to a base case and one step.
These are single local runs on a warm server.

| Machine | Product of all fields | Base case | One step |
| --- | ---: | ---: | ---: |
| Counter | 2.1 s | 1.2 s | 1.2 s |
| Turn | 9.1 s | 3.7 s | 4.0 s |
| Job runner | 52.9 s | 2.6 s | 2.8 s |

Both forms gave the same verdict on the original and on five damaged job runners.
Four broke the step and one broke the initial state.
The [last job-runner mutant](../examples/job-runner/mutants.tsv) keeps one such case as a control, and TLC rejects it independently.

Splitting the step did not help.
Each of the 11 conclusions and 8 named actions took about as long alone as the whole step, so a split would multiply the cost.

We did not add range types.
Of the job runner's five integers, only the backoff has constant bounds.
The others are bounded by a parameter, which needs an invariant in any case.

## 2026-12-21 — Can Chord be an ordinary declaration?

Chord used to join strings into a machine with fields such as `head1`.
The [original](../examples/chord/original.fnl) and [corrected](../examples/chord/corrected.fnl) protocols now use [`for` and arrays](machine-language.md#fixed-ranges).
Before removing the old builder we compared every query on the corrected protocols' 2,577 and 17,851 reachable states.
We also compared 216,036 queries on each original variant, which covers part of its state space.
Enabled actions and successors agreed after renaming fields.

The first draft of the corrected protocol added a liveness test to the first query.
The comparison found it at once, although the draft still elaborated and compiled.
The real protocol checks that peer on the second query.

## 2026-12-20 — Can the same approach work without Lisp macros?

We chose to keep machine declarations in the programmer’s host language.
A standalone syntax would leave open the question we care about most, whether we can verify properties of the policy a programmer actually calls from an application.

The [Fennel and Hy comparison](../conformance/README.md#portability-findings) exposed differences in truthiness, equality and integer arithmetic.
Both hosts also give macros access to source forms before evaluation.
Clojure would retain that advantage, so we chose TypeScript as the next experiment to isolate the role of macros.

The [proposed experiment](https://github.com/acmiyaguchi/lemma-machines/issues/35) uses the TypeScript compiler API to inspect declarations.
One useful test is the input that fills the counter exactly.
The implementation must select `add-to-limit`, stop counting and record the reason.
Checking only the final count would miss an implementation that took `add-below` and kept counting.

## 2026-12-20 — Counter results

The [TypeScript prototype](../hosts/typescript/README.md) captures the policy without running it.
After stripping locations, the three frontends produce identical counter IR.
The JavaScript module agrees on 16 handwritten observations and on three initializations and all 168 queries from the finite exploration.
TLC checked 21 reachable states and a separate set of 33 states for induction.

Changing the first add guard to accept equality exposed the predicted error in both JavaScript and TLC.
Replacing checked subtraction with signed wraparound changed dispatch on a well-typed but unreachable state.
This second example explains why the finite domain alone cannot establish the error behavior of a host API.

The result justifies trying the [probe](../ir/fixtures/probe/machine.hy) before extending TypeScript to the turn policy.
Present false, eager defaults and later guard failures would exercise semantics that the counter leaves open.
TypeScript shares normalization with Hy, so handwritten type expectations and the independent Fennel exporter remain important.

## 2026-12-20 — From the probe to a typed turn policy

The [probe](../ir/fixtures/probe/machine.ts) exposed a choice in the TypeScript syntax.
An eager default must still signal overflow in the fallback when the option holds a value.
A JavaScript `??` expression skips the fallback in that case.
We used an explicit `defaultValue` call and kept the ordinary lazy conditional.
A deliberately lazy implementation fails observation 11 and a sequential swap fails observation 2.

The [turn comparison](preservation.md#what-carries-over-to-turn) exercised all nine parameter tuples and 2,279 reachable queries.
The separate [steering rule](steering-contract.md) caught 20 wrong refusal counts on an export whose seven state invariants still held.
A model edit that removed one reply left the reachable state set unchanged because another input reached the same successor.
Retaining the input index through TLC graph exploration exposed that missing edge.

The [typed consumer](../hosts/typescript/consumer.cts) used only the application and policy files at runtime.
The finite evidence applies under the caller assumptions in the preservation contract.
The application still decides which inputs to send and when to perform external effects.

## 2026-12-20 — When does a Chord ring split?

[The published Chord failure](../examples/chord/README.md#the-split) illustrates why an observer needs the meaning of a link.
Each old member kept a live backup, so both failures passed the local preconditions.
Following the first live entry already revealed two rings after the second failure.
Watching only explicit pointer updates would have placed the split two operations too late.

In the [corrected search](../examples/chord/README.md#corrected-safety), every reachable state at both bounds had a route to an idle ideal ring using maintenance alone.
This is an existence result.
An adversarial scheduler can ignore a peer that needs repair.
The [recorded execution](../examples/chord/README.md#delivery-and-recovery) tests delayed delivery across a failure and recovery under one particular schedule.

The [Alloy comparisons](../examples/chord/README.md#alloy-comparison) also exposed a boundary of the reference.
Its ordered-node successor is undefined at the largest identifier.
The executable example uses circular increment for padding and checks that case separately.

## 2026-12-21 — What does an output add that the state cannot show?

The [turn policy](../examples/turn/machine.fnl) moves to `execute` when the model calls tools, and a host had to infer the request from that phase.
We added [outputs](machine-language.md#outputs) to a [companion machine](../examples/turn-requests/machine.fnl) whose transitions equal the turn policy after erasing them.
Dropping the tool request leaves all 53 reachable states and seven invariants intact.
Only the handwritten outputs and an independent rule about each phase catch it.

We kept outputs on the step and out of the model state.
A repeated output on a self-loop would otherwise look like stuttering in TLA+.
Both models now judge each accepted input directly, and the [heartbeat](../verification/fixtures/heartbeat/machine.fnl) loses one of two identical outputs as a control.

Hy and TypeScript do not have outputs yet.
No application outside Fennel uses them, and porting now would triple the cost of changing the design.
Their readers reject version 2 by name.

## 2026-12-21 — Can a second elaborator agree byte for byte?

Hy and TypeScript now accept the whole language, through one [Python elaborator](../hosts/python/lemma/elaborate.py) that shares no code with the [Fennel one](../hosts/fennel/src/lemma-machines/ir.fnl).
Printing every Fennel machine as Hy and [comparing the results](../conformance/surfaces.py) covers far more than the paired files alone.
All of them matched, including generated helper names.

The paired files still matter, since a printed copy inherits any mistake in the Fennel source.
Each new case has observations written by hand.
Four cases also replay every reachable call in Lua, Python and JavaScript.

The mailbox showed a cost.
Its portable form is 516 KB because the format is a tree and repeats each shared `let` value.
Reading it through the Hy reader took 55 seconds, so the codec now has its own small reader, and the Python backend generates Python source.
A step then takes about 10 µs in Python and 8 µs in JavaScript, although both still evaluate a shared value more than once.

## 2026-12-21 — Can one declaration hold the policy and its history?

The batch port still wrote every decision twice, because its laws need each task's outcome and the policy keeps only counters ([#68](https://github.com/acmiyaguchi/lemma-machines/issues/68)).
A [checking block](machine-language.md#checking-blocks) now holds that record, the runtime's promises and the laws beside the policy.
We build the shipped machine with the block removed, so no rule about what it may read has to be enforced later.

The [earlier system](../verification/fixtures/batch-system/system.fnl) stays as a reference.
Both reach the same 5,014 states by the same 7,412 steps.

Removing the copy also removed a check.
The refinement caught any decision that differed, whether or not a law mentioned it.
Two planted faults broke no law: a finished run that yields again, and a cancelled run that never commits.
Both are now stated in the [companion](../examples/batch/verify.fnl).

Hy and TypeScript accept the block too, and all three hosts must export the same bytes for both machines.
A planted fault found a gap in checking exported files.
A changed guard in the shipped file looked like one more assumption, so an out-of-date pair passed.
`lemma-check` now requires that one export contains the other.

## 2027-01-01 — What did an application need?

For [#65](https://github.com/acmiyaguchi/lemma-machines/issues/65), fen shipped its [turn and batch policies](https://github.com/acmiyaguchi/fen/pull/783) from declarations and [checked the scheduler's assumptions on agent traces](https://github.com/acmiyaguchi/fen/pull/788).
The declarations generate ordinary Fennel modules ahead of time.
The application needs neither the macro loader nor the checker at runtime.

The [turn properties](https://github.com/acmiyaguchi/fen/blob/f73c7fe2/spec/core/turn/properties.fnl) specify how steering resets refusals independently of the implementation.
The [batch declaration](https://github.com/acmiyaguchi/fen/blob/f73c7fe2/spec/core/batch/machine.fnl) keeps counters in production and tracks individual tasks only while checking.
The [execution monitor](https://github.com/acmiyaguchi/fen/blob/f73c7fe2/spec/core/batch/agent_conform_test.fnl) observes resume order and round boundaries that the policy assumes.
These observations test the runtime on concrete executions and leave universal refinement open.

Neither policy needed nested records or a machine composition operator.
The agent owns transcript mutation and the scheduler owns coroutine effects.
Keep those boundaries in the application until a policy needs to reason about their joint state.
The missing library operation was [standalone generation with selected helpers](https://github.com/acmiyaguchi/lemma-machines/pull/72), so consumers can expose a helper without walking the macro expansion themselves.

# Roadmap

[The central question](https://github.com/acmiyaguchi/lemma-machines/issues/29) is when a property proved about a model also holds for the policy running in a host application.
The [preservation contract](preservation.md) describes the evidence we have today.

## Shared semantics

The M6 [elaboration guide](elaboration.md), [expression rules](semantics.md) and [shared cases](../conformance/README.md#shared-cases) describe how Fennel and Hy declarations become [portable IR](../ir/README.md).
The [TypeScript reader](../hosts/typescript/README.md) now captures the same four examples.
Keep independent expectations for new expressions and for decisions that produce identical successor states.

## After the turn policy

The [M7 checks](preservation.md#what-carries-over-to-turn) compare every reachable decision in the bounded turn domain across Lua, Python, JavaScript, Quint and TLC.
The [application](../hosts/typescript/consumer.cts) exercises the generated policy without development tools at runtime.

The [steering contract](steering-contract.md) catches a defect that passes all generated state invariants.
When expanding coverage, prioritize independently stated transition properties that can distinguish such decisions.
For any further host experiment, use the boundary probe and the shared cases before relying on aggregate state counts.

## Language support for applications

The [M10 milestone](https://github.com/acmiyaguchi/lemma-machines/milestone/12) added outputs, decision trees, a checked step, fixed ranges and arrays to the Fennel host.
Port a form to Hy or TypeScript once an application there needs it.
Use the language for a real host policy before adding records, range types or composition.

## Scheduled protocols

The [Chord example](../examples/chord/README.md) checks structural safety during churn and finds recovery paths from every reachable state at two bounds.
The [M9 checks](https://github.com/acmiyaguchi/lemma-machines/milestone/11) distinguish convergence under serialized maintenance from starvation under strong tag fairness.
Investigate weaker delivery and scheduling assumptions that still suffice for convergence.
Keep that question separate from the existence of a repair path and from replay of one schedule.

See the [research journal](research-journal.md) for the findings and the [issue tracker](https://github.com/acmiyaguchi/lemma-machines/issues) for actionable work.

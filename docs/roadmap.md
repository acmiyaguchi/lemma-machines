# Roadmap

[The central question](https://github.com/acmiyaguchi/lemma-machines/issues/29) is when a property proved about a model also holds for the policy running in a host application.
The [preservation contract](preservation.md) describes the current evidence.

## Shared semantics

The M6 [elaboration guide](elaboration.md), [expression rules](semantics.md) and [shared cases](../conformance/README.md#shared-cases) describe how Fennel and Hy declarations become [portable IR](../ir/README.md).
The [TypeScript reader](../hosts/typescript/README.md) now accepts the whole language, as Hy does.
Keep independent expectations for new expressions and for decisions that produce identical successor states.

## After the turn policy

The [M7 checks](preservation.md#what-carries-over-to-turn) compare every reachable decision in the bounded turn domain across Lua, Python, JavaScript, Quint and TLC.
The [application](../hosts/typescript/consumer.cts) exercises the generated policy without development tools at runtime.

The [steering contract](steering-contract.md) catches a defect that passes all generated state invariants.
When expanding coverage, prioritize independently stated transition properties that can distinguish such decisions.
For any further host experiment, use the boundary probe and the shared cases before relying on aggregate state counts.

## Production readiness

The [M11 milestone](https://github.com/acmiyaguchi/lemma-machines/milestone/13) turns the library into something another repository can depend on.
The language now covers the bounded policies tried so far, except those that need composition.
The [CI workflow](../.github/workflows/check.yml) runs every check.
[fen](research-journal.md#2027-01-01--what-did-an-application-need) ships two policies and checks their runtime assumptions.
The [v0.1.0 release](https://github.com/acmiyaguchi/lemma-machines/releases/tag/v0.1.0) predates checking blocks and standalone module generation.
The [batch example](../examples/batch/README.md) shows how to replace a Quint model of a policy, and what still needs Quint.

## Scheduled protocols

The [Chord example](../examples/chord/README.md) checks structural safety during churn and finds recovery paths from every reachable state at two bounds.
The [M9 checks](https://github.com/acmiyaguchi/lemma-machines/milestone/11) distinguish convergence under serialized maintenance from starvation under strong tag fairness.
Investigate weaker delivery and scheduling assumptions that still suffice for convergence.
Keep that question separate from the existence of a repair path and from replay of one schedule.

See the [research journal](research-journal.md) for the findings and the [issue tracker](https://github.com/acmiyaguchi/lemma-machines/issues) for actionable work.

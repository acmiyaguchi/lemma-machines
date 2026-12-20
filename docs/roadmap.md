# Roadmap

[The central question](https://github.com/acmiyaguchi/lemma-machines/issues/29) is when a property proved about a model also holds for the policy running in a host application.
The [preservation contract](preservation.md) describes the evidence we have today.

## Shared semantics

The M6 [elaboration guide](elaboration.md), [expression rules](semantics.md) and [shared cases](../portable/README.md#shared-cases) document how a Fennel or Hy declaration becomes [portable IR](portable-ir.md).
Keep independent expectations for new expressions and for decisions that produce identical successor states.

The [preservation checks](preservation.md#what-carries-over-to-turn) cover every reachable turn query in Lua.
Extending the Quint and TLC relation comparison to turn would test the model translations on a policy with more input variants and optional values.

## After the TypeScript counter

The [TypeScript experiment](../portable/typescript/README.md) establishes that a typed counter declaration can feed both executable JavaScript and a finite model.
The next useful case is the [boundary probe](../portable/machines/probe.hy).
Test optional booleans, evaluation order, simultaneous updates and overlapping guards before attempting the full turn policy or another host such as Clojure.

See the [research journal](research-journal.md) for the reasoning behind this order.

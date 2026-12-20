# Research journal

## 2026-12-20 — Can the same approach work without Lisp macros?

We chose to keep machine declarations in the programmer’s host language.
A standalone syntax would leave open the question we care about most, whether we can verify properties of the policy a programmer actually calls from an application.

The [Fennel and Hy comparison](../portable/README.md#portability-findings) exposed differences in truthiness, equality and integer arithmetic.
Both hosts also give macros access to source forms before evaluation.
Clojure would retain that advantage, so we chose TypeScript as the next experiment to isolate the role of macros.

The [proposed experiment](https://github.com/acmiyaguchi/lemma-machines/issues/35) uses the TypeScript compiler API to inspect declarations.
One useful test is the input that fills the counter exactly.
The implementation must select `add-to-limit`, stop counting and record the reason.
Checking only the final count would miss an implementation that took `add-below` and kept counting.

## 2026-12-20 — Counter results

The [TypeScript prototype](../portable/typescript/README.md) captures the policy without running it.
After stripping locations, the three frontends produce identical counter IR.
The JavaScript module agrees on 16 handwritten observations and on three initializations and all 168 queries from the finite exploration.
TLC checked 21 reachable states and a separate set of 33 states for induction.

Changing the first add guard to accept equality exposed the predicted error in both JavaScript and TLC.
Replacing checked subtraction with signed wraparound changed dispatch on a well-typed but unreachable state.
This second example explains why the finite domain alone cannot establish the error behavior of a host API.

The result justifies trying the [probe](../portable/machines/probe.hy) before extending TypeScript to the turn policy.
Present false, eager defaults and later guard failures would exercise semantics that the counter leaves open.
TypeScript shares normalization with Hy, so handwritten type expectations and the independent Fennel exporter remain important.

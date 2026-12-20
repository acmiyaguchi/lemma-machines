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

This is a design decision.
We have no TypeScript conformance results yet.

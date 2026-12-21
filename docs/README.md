# Documentation guide

Start with the [capped counter](../examples/counter/README.md).
Run `nix develop -c make demo` from the repository root, then [follow one decision](machine-theory.md#worked-example-an-exact-limit-add) from the declaration to the model.
The [theory overview](machine-theory.md) explains which claims each check supports.

## Write and run a machine

| Goal | Where to start |
| --- | --- |
| Learn the syntax and execution rules | [Language reference and tutorial](machine-language.md) |
| Check safety and liveness under scheduling assumptions | [Fennel verification grammar](verification-grammar.md) |
| Use a machine in another project | [Fennel and Lua](../hosts/fennel/README.md), [Hy and Python](../hosts/python/README.md), [TypeScript and JavaScript](../hosts/typescript/README.md) |
| Compare policies, puzzles and distributed protocols | [Worked examples](../examples/README.md) |
| Add a host, checker or example | [Contributor exercises](contributing.md) and [compatibility baseline](m8-baseline.md) |

## Follow the theory

1. [Sequential machine theory](machine-theory.md) defines decisions, labeled transitions, safety, progress and the assumptions needed to transfer invariants.
2. [Elaboration](elaboration.md) explains how a declaration becomes a typed tree.
   [Expression semantics](semantics.md) covers type judgments, evaluation order, errors and arithmetic.
3. [Machine and trace format](../ir/README.md) specifies the shared v1 data.
   [Conformance](../conformance/README.md) compares declarations and observations across hosts.
4. [Finite exploration](exploration.md) explains reachability, shortest witnesses and replay.
   [Quint and Apalache](quint.md) and [TLA+ and TLC](tlc.md) describe the two model encodings and their proof obligations.
5. [Semantic preservation](preservation.md) connects runtime decisions to model results for the counter and turn policy.
   Its [Lean section](preservation.md#mechanized-proofs) identifies exactly what has been mechanized and what stays trusted.

## Investigate a surprising result

- **Two implementations agree on the wrong action.** The [steering contract](steering-contract.md) checks intent independently of the shared elaborator.
- **Reachability passes but induction fails.** Compare the [starting states for induction](quint.md#three-levels-of-evidence) with [TLC's counterexample interpretation](tlc.md#interpretation).
- **A repair path exists from every state.** The [Fennel progress guide](progress.md) shows how to check whether every allowed schedule eventually keeps Chord ideal.

## Research and design

The [research journal](research-journal.md) records dated experiments and decisions.
The [roadmap](roadmap.md) lists open questions.
The [extensions note](extensions.md) sketches explicit outputs, choices, process composition and scheduling beyond the shipped language.

# Changelog

## Unreleased (0.1.0)

This will be the first tagged version.

- Machines have outputs, fixed ranges, arrays, `let`, `choose` and a checked step.
- `*` with a constant, `min`, `max`, `count` and `first` are available in expressions.
- Outputs can be conditional or repeated over a range.
- Arrays are allowed in inputs, outputs and helper parameters, and can hold hundreds of elements.
- `lemma-check` checks invariants, companion properties and refinement without a solver.

## What stays compatible

Before 1.0, a minor version may break anything listed as unstable, and this file will say so.

| Part | Promise |
| --- | --- |
| Version 1 machine and trace JSON | Stable. Existing documents keep their meaning and their bytes. |
| Generated Lua API (`initial`, `step`, `step-with-action`) | Stable within a minor version |
| Syntax in the [language reference](docs/machine-language.md) | Stable within a minor version |
| Version 2 JSON, which adds outputs | Unstable. Conditional outputs were added to it in this version. |
| Companion syntax, `lemma-check` options and refinement files | Unstable |
| Hy and TypeScript hosts | Experimental. They support version 1 only, so no outputs. |
| Generated Quint and TLA+ text | No promise. It is regenerated on each run. |

# Changelog

## 0.1.0

This is the first tagged version.

- Machines have outputs, fixed ranges, arrays, `let`, `choose` and a checked step.
- `*` with a constant, `min`, `max`, `count` and `first` are available in expressions.
- Outputs can be conditional or repeated over a range.
- Arrays are allowed in inputs, outputs and helper parameters, and can hold hundreds of elements.
- Records, arrays indexed by name and queues. A queue has no limit at run time, only in a check.
- Hy and TypeScript accept every form of the language.
- The Python backend generates Python source instead of Hy forms.
- `:stop-outside` checks a policy whose runs can leave the finite domain.
- Each release has a [package for each language](docs/releases.md).
- `lemma-check` checks invariants, companion properties and refinement without a solver.

## What stays compatible

Before 1.0, a minor version may break anything listed as unstable, and this file will say so.

| Part | Promise |
| --- | --- |
| Version 1 machine and trace JSON | Stable. Existing documents keep their meaning and their bytes. |
| Generated Lua API (`initial`, `step`, `step-with-action`) | Stable within a minor version |
| Syntax in the [language reference](docs/machine-language.md) | Stable within a minor version |
| Version 2 and 3 JSON, which add outputs and queues | Unstable. Conditional outputs were added to version 2 in this version. |
| Companion syntax, `lemma-check` options and refinement files | Unstable |
| Hy and TypeScript hosts | Experimental. They accept the whole language, but their APIs may change. |
| Generated Quint and TLA+ text | No promise. It is regenerated on each run. |

# From a host declaration to portable IR v1

The [Fennel elaborator](../hosts/fennel/src/lemma-machines/ir.fnl) and [Hy frontend](../hosts/python/lemma/frontend.py) read unexpanded forms inside a machine.
They resolve names and infer types before any backend runs.
The result is a tree of records and sequences.
The [wire format](../ir/README.md) encodes that tree inside `(lemma-ir 1 …)`.
The envelope, record key ordering and string escaping belong to the codec.

The [TypeScript reader](../hosts/typescript/capture.cjs) walks the compiler's syntax tree and uses the same [normalizer](../hosts/python/lemma/schema.py) as Hy.
For example, the [turn declaration](../examples/turn/machine.ts) spells the helper `tools$q` and the initializer parameter `tool$hchoice`.
Their IR names are `tools?` and `tool-choice`.
Field keys and literal bracket reads preserve the exact string, so `state["disabled?"]` reads `disabled?`.
See the [capture rules](../hosts/typescript/README.md#what-is-captured) for the supported subset and rejection cases.

## Building the tree

A machine has eight keys, including empty lists for unused declaration groups.
Write `[X]` for an ordered sequence of X and `T` for a type record.

| Key | Shape | Source |
| --- | --- | --- |
| name | string | Symbol after `defmachine` |
| state | [field] | One state declaration |
| inputs | [{kind, fields: [field]}] | One variant per input tag, with an empty list for omitted fields |
| params | [field] | Initializer parameter vector |
| init | {requires: [expression], fields: [assignment]} | One initializer |
| helpers | [{name, params: [field], body, type}] | Each `defn` with its inferred result type |
| actions | [{name, input, guard, update: [assignment]}] | Each action with its input tag |
| invariants | [{name, expr}] | Each invariant with its predicate |

A field is `{name, type: T}` and an assignment is `{field, value: expression}`.
Strip the leading colon from keyword tags, keys and values.
Preserve the spelling of names, including hyphens.
Sort state fields, variant fields and assignments by field name and variants by tag in byte order.
Preserve parameter, requirement, helper, action, invariant and argument order within each sequence.
Action order determines priority even when the names would sort differently.

1. Collect state and input declarations before resolving references.
   A field shared across input variants must have the same type wherever it appears.
2. Resolve each helper body against its own parameters and earlier helpers.
   Record its inferred type before processing the next helper.
   Helpers, actions and invariants share a namespace for duplicate detection.
3. Make all helpers available to the initializer, actions and invariants.
   Only the initializer sees its parameters.
   Actions see state and the fields of their declared input variant.
   Invariants see state alone apart from helpers.
4. Check requirements, guards and invariants as booleans and assignments against their declared state fields.
   Reject unknown targets and missing required initial fields.
   Leave omitted fields out of the assignment list.
   Initialization fills omitted options with absence and a step retains omitted fields from the old state.

Fennel also accepts [`on`, `choose` and `let`](machine-language.md#decision-trees), which rewrite to these same actions and expressions.
They add no IR operation.
[Hy and TypeScript](../hosts/python/lemma/elaborate.py) share a second implementation of the same rewrite.
The Fennel turn policy uses them while the Hy and TypeScript versions write the plain actions, so the tree comparison doubles as a check of the rewrite.

## Expression records

Declared scalar types have a single `kind` of `int`, `bool` or `str`.
An enum has `kind: enum` and a sorted, duplicate-free string list `values`.
An option has `kind: option` and an inner type `of` that cannot itself be optional.
Every expression carries `op` and its inferred `type` in addition to the payload below.

| Source | op | Payload |
| --- | --- | --- |
| Integer, boolean, string or keyword | lit | value |
| Parameter reference | var | name |
| `state.x` or `input.x` | state or input | field equal to x |
| Helper invocation | call | name and args |
| Built-in invocation | operator spelling | args |
| `nil` in Fennel or `None` in Hy | none | No payload |
| Implicit lift to an option | some | arg containing the original expression |

A literal string or keyword has inferred type `{kind: strlit, value: s}`.
An uncontextualized absence has type `{kind: none}`.
At an optional assignment a bare absence becomes a typed `none` and an assignable scalar becomes a typed `some`.
The [portable validator](../hosts/python/lemma/schema.py) recomputes types and checks the normalized form.
The built-ins are `and or not = not= < <= > >= + - if default some?`.
Keep conditional arms in the flat argument sequence.

The initializer, helpers, actions, invariants and expressions may carry an `at` string for diagnostics.
Hy uses the filename and starting line.
Fennel falls back to an enclosing location when the reader supplies no location for a leaf.
For comparisons recursively remove only `at` and retain all types and sequence order.

## Executable example

The [Fennel declaration](../ir/fixtures/clear/machine.fnl) uses `(input :clear {})` and `(action preferred :clear true {:flag nil})`.
The [Hy declaration](../ir/fixtures/clear/machine.hy) uses `(input :clear)` and `(action preferred :clear True {:flag None})`.
Both must produce the [handwritten tree](../conformance/elaboration.py) with state slots ordered as count then flag.
The initializer has one assignment to count and no assignment to flag.
Each action has one assignment to flag with value `{op: none, type: {kind: option, of: {kind: bool}}}`.
Changing the target to `{:missing nil}` or `{:missing None}` must fail with an undeclared field error.

Run `nix develop -c make portable CASE=clear` to compare both exports with the tree and replay both on Lua and Python.
Starting from count 7 and a present false flag, both actions are enabled in the order preferred then fallback.
The first clears the flag and retains count 7.
The controls change the inferred integer type and reverse the actions separately.
Neither change can pass the tree comparison even though reversing the actions preserves the final state.

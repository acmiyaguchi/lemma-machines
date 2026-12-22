# Sequential machines and replay

This page specifies version 1, the [outputs](#version-2-outputs) that version 2 adds and the [queues](#version-3-queues) that version 3 adds.

This format describes a deterministic transition function and a separate enabled-action query. A model checker supplies its own domains, bounds and search strategy. No solver or host syntax is part of the machine.

## Decisions

1. Check the declared argument types and bind initialization parameters by position. Evaluate requirements in order. The first false requirement rejects initialization with its one-based index. Otherwise evaluate the initial fields, filling omitted options with absence. All other fields are required.
2. A state is a complete typed record. An input selects a declared variant by its string tag and supplies that variant's fields. Invalid data is malformed before evaluation. For each action of that variant evaluate its guard against the same state and input. The enabled query returns every matching name in declaration order.
3. Step stops at the first true guard. No match means disabled. Multiple matches signal overlap even if their updates coincide. A later guard error can fail the enabled query independently of step. Evaluate all selected assignments against the old snapshot, retain omitted fields and return a fresh record. Explicit absence clears an option. No operation changes caller data.
4. Invariants are predicates on states for checking. They do not participate in dispatch.

Booleans are strict. Ordered short-circuit `and`, `or` and unary `not` return booleans. Multiway `if` evaluates only the first matching value or the final fallback. Integer addition, subtraction and ordered comparisons use exact integers. A bounded backend must declare its range and signal overflow before wrapping. Equality and inequality compare values, including option presence. Strings compare by bytes. An enum is a finite set of strings.

Helpers are pure and can see their typed parameters and earlier helpers. Only actions see input. Actions and invariants see state. Calls evaluate arguments in order. Options have two constructors, none and some, including some false. Nested options are excluded. `some?` tests presence. `default` evaluates both operands and selects the fallback only on absence. An evaluation error produces no result.

## Canonical data

[wire.fnl](../hosts/fennel/src/lemma-machines/wire.fnl) writes one ASCII form with one space between adjacent elements and no trailing newline. Read it as data with reader evaluation disabled. The symbols are the envelope and container tags and the boolean tokens `true` and `false`. Map those tokens explicitly if the host reads them as symbols.

```text
document = (lemma-ir version machine) | (lemma-trace version trace)
version  = 1 | 2 | 3
value    = true | false | integer | string | (seq value*) | (record entry+)
entry    = (string value)
```

Integers use minimal signed decimal without a plus sign or negative zero. The Fennel codec supports signed 64-bit integers. Strings are double quoted. Encode each byte outside printable ASCII, plus quote, backslash and percent, as percent followed by two uppercase hex digits. Thus a newline is `%0A`. Sort record keys by unescaped byte order, unique. Preserve sequence order. The sole empty collection is `(seq)`. Sharing has no meaning. Reject cycles, holes, mixed keys, floats, unknown tags, extra forms and unsupported versions. A schema extension requires a new version.

## Machine records

Names below are literal string keys. Brackets denote ordered sequences in this description. The [elaborator](../hosts/fennel/src/lemma-machines/ir.fnl) defines the normalized data written by the codec.

| Record | Fields |
|---|---|
| Machine | name, state [field], inputs [variant], params [field], init, helpers [helper], actions [action], invariants [invariant] |
| Field | name, type |
| Variant | kind, fields [field] |
| Init | requires [expression], fields [assignment], at |
| Helper | name, params [field], body, type, at |
| Action | name, input (variant tag), guard, update [assignment], at |
| Assignment | field (name), value (expression) |
| Invariant | name, expr, at |
| Type | kind is int, bool, str, enum (values [string]), option (of type), strlit (value string) or none |
| Expression | op, type, at and the operands below |

Literal `lit` carries value. `none` has no operands, `some` carries arg, state and input references carry field, and `var` carries name. A `call` carries name and args. Remaining operations carry args in evaluation order, using the [language operators](../docs/machine-language.md) including `=`, `not=`, `+`, `-`, `<`, `<=`, `>` and `>=`. Conditional args alternate condition and branch with a final fallback.

Sort state and variant fields and assignments by field name, variants by kind and distinct enum values by byte order. Preserve parameter, requirement, helper, action and invariant order. The optional diagnostic string `at` contains file and line. It participates in serialization. Use `ir.strip-locations` before writing to compare machines across source paths.

## Trace records

A trace contains machine (name) and events (ordered independent observations). Pair it with the exact machine artifact. An initialization event has init (parameter slots). A transition event has pre (state slots), input (variant tag), args (variant slots), enabled (ordered names) and, on success, action (selected name). Each successful event has post (state slots). A failed event instead carries failure, one of `requirement`, `disabled`, `malformed` or `evaluation`. Omit enabled if the query failed. A trace captures the failure class. Replay against source additionally checks requirement numbers and disabled messages.

Slots follow the corresponding declaration order. Required slots contain their scalar. Option slots are empty or singleton sequences. For example, `(seq 0 (seq) (seq false))` encodes zero, absence and present false. The Fennel adapters `wire.slots` and `wire.unpack-slots` convert records to and from these sequences.

```fennel
(local wire (require :lemma-machines.wire))
(local interp (require :verification.reference.interpreter))
(local machine (assert (interp.parse source filename)))
(local encoded (wire.write :ir machine))
(local handle (interp.load (wire.read :ir encoded)))
```

## Checking blocks

A [checking block](../docs/machine-language.md#checking-blocks) adds nothing to the format.
A host exports the machine without it, and `--checked` exports a second machine that has the block's fields, events, promises and laws merged in.
Both are ordinary documents, and nothing in either records which it is.

## Version 2: outputs

Version 2 adds one thing to version 1, an ordered list of outputs on each successful transition.
A document uses version 2 exactly when it contains outputs, so every document has one valid encoding and version 1 documents keep their bytes.
A reader names any version it does not support.

| Record | Added fields |
|---|---|
| Machine | outputs [variant], nonempty and sorted by kind |
| Action | emit [emission], possibly empty and in emission order |
| Emission | kind (output variant), fields [assignment], and optionally when (a bool expression) |
| Trace event | outputs [{kind, args}] on a successful transition, in emission order |

An output variant has the shape of an input variant, and a field name has one type across all of them.
Every action of the machine has `emit`, and every emission assigns every field of its kind.
An option left out of the source is recorded as `none`.
Fields are evaluated against the pre-state and input after an action is selected.
An emission with `when` is dropped if that expression is false, and its fields are then not evaluated.
Any evaluation error fails the whole step, so no successor or partial list is observable.
In a trace, `args` are slots in declaration order, like those of an input.

Outputs belong to a step and are not part of the state.
Two steps may leave the same state and emit the same outputs, and a trace still records both events.
Removing `outputs` and every `emit` gives a version 1 machine with the same transitions.

The [Fennel codec](../hosts/fennel/src/lemma-machines/wire.fnl) reads and writes every version, and the [checked Lua adapter](../hosts/fennel/lua.fnl) runs them.
The Python and TypeScript hosts read, write and run them too.

## Version 3: queues

A document uses version 3 exactly when a state field, output field, helper parameter or helper result is a queue.
Outputs keep their version 2 form.

| Record | Added fields |
|---|---|
| Type | kind is queue (of an item type), and an item type may be record (fields [field], sorted by name, scalar types only) |

| Operation | Operands | Result |
|---|---|---|
| `queue` | none | An empty queue |
| `push` | args [queue, one value per item field] | The queue with that item last |
| `remove` | args [queue, index] | The queue without that item, or unchanged outside its range |
| `length` | args [queue] | The number of items |
| `item` | args [queue, index], field for a record item | An option, absent outside the range. An optional field stays one option. |
| `find` | args [queue, captured values], params [field] for those values, item (the bound name) and body | The first index whose body is true, or 0 |

A `find` body refers only to its params and to `item`, or `item.field` for a record, so nothing is shared across its boundary.
It is evaluated in order and stops at the first match.
No operation can fail.

In a trace, the slot of a queue is a record with one entry, `queue`, whose items are scalars or slot sequences.

## Implementations and evidence

The [Fennel exporter](../hosts/fennel/README.md#exporting-fennel-from-another-project) elaborates trusted source and writes v1.
The Fennel reader checks canonical syntax by reprinting and assumes trusted elaborated data.
The [Python codec](../hosts/python/lemma/codec.py) additionally validates declarations, references and expression types.
Pass the machine to the trace reader to check typed slots and action names.
Malformed observations can deliberately supply invalid arguments.

The [portable runners](../conformance/README.md#portability-findings) check signed 64-bit arguments and intermediate arithmetic on both hosts.
The default Lua macro retains native arithmetic and expects well-typed records from callers.
The [wire tests](../hosts/fennel/tests/wire_test.fnl) and [four-way replay](../conformance/conformance.py) compare selected observations against handwritten expectations.
Quint checks assume finite domains and mathematical integers.
These checks do not establish compiler correctness or general equivalence.

Representation fixtures for all three hosts are in [fixtures/](fixtures/).
The [case registry](../conformance/cases.py) selects declarations, and [handwritten observations](../conformance/observations.py) provide independent expectations.

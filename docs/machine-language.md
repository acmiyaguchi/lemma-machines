# Machine language reference

This page describes the sequential machine language that `defmachine` accepts today, and walks through one runnable machine.
It describes shipped behavior only, using the [elaborator](../hosts/fennel/src/lemma-machines/ir.fnl), the [Fennel emitter](../hosts/fennel/src/lemma-machines/fennel.fnl), the [macros](../hosts/fennel/src/lemma-machines/macros.fnl) and the [Quint adapter](../verification/quint/quint.fnl) as ground truth.
The language originated as a test-only pilot in fen (see the [pilot report](https://github.com/acmiyaguchi/fen/blob/f178cbff62e47bb05a7081be3b78a2abf03700eb/docs/executable-machines.md)).
The [theory note](machine-theory.md) states the semantics more formally, and the [roadmap](https://github.com/acmiyaguchi/lemma-machines/issues) lists open work.

## Portable execution

[Elaboration to portable IR](elaboration.md) maps host declarations to a typed tree and gives an executable example.
The [typing and evaluation rules](semantics.md) cover each expression, including type joins, coercions and evaluation failures.

The [Hy frontend and runtime](../hosts/python/README.md) share the [machine and trace format](../ir/README.md) with Fennel.
They accept every form on this page.
Hy spells boolean literals `True` and `False` and absence `None`.
The portable Lua adapter and Hy backend reject malformed records and distinguish booleans from integers.
They check signed 64-bit arithmetic at every intermediate operation and report overflow as an evaluation failure.
The Fennel tutorial below uses the original macro with native Lua arithmetic and caller-supplied typed records.

The optional [TypeScript frontend](../hosts/typescript/README.md#what-is-captured) accepts the same forms in [TypeScript syntax](../hosts/typescript/README.md#what-is-captured).
The [reader](../hosts/typescript/capture.cjs) uses the compiler API and never runs the declaration.
The [checked JavaScript module](../hosts/typescript/runtime.cjs) uses signed 64-bit `bigint` values, well-formed Unicode strings and `undefined` for absence.
The [builder](../hosts/typescript/ts_machine.py) also emits TypeScript declarations for the standalone Node API.

## Tutorial: a capped counter

The tutorial machine lives in [`examples/counter/`](../examples/counter/machine.fnl).
It counts up to a limit, then stops until it is reset.
[`tutorial_test.fnl`](../examples/counter/tutorial_test.fnl) asserts every observation and diagnostic quoted below.

```fennel
(import-macros {: defmachine} :lemma-machines.macros)

(defmachine capped-counter
  (state {:count int
          :limit int
          :mode (enum :counting :stopped)
          :note (option str)})
  (input :add {:by int})
  (input :stop {:why (option str)})
  (input :reset {})
  (init [limit int] (requires (> limit 0))
        {:count 0 :limit limit :mode :counting})
  (defn room [count int limit int] (- limit count))
  (action add-below :add
          (and (= state.mode :counting) (> input.by 0)
               (< input.by (room state.count state.limit)))
          {:count (+ state.count input.by)})
  (action add-to-limit :add
          (and (= state.mode :counting) (> input.by 0)
               (>= input.by (room state.count state.limit)))
          {:count state.limit :mode :stopped :note "limit"})
  (action stop :stop (= state.mode :counting) {:mode :stopped :note input.why})
  (action reset :reset (= state.mode :stopped)
          {:count 0 :mode :counting :note nil})
  (invariant count-in-range
             (and (>= state.count 0) (<= state.count state.limit)))
  (invariant counting-below-limit
             (or (= state.mode :stopped) (< state.count state.limit)))
  (invariant note-only-when-stopped
             (or (not (some? state.note)) (= state.mode :stopped))))
```

Run it with the fast suite; no model checker is needed.

```sh
make test TESTS=examples/counter
```

### Initialize

`(require :examples.counter.machine)` returns `{: name : initial : step : enabled : actions}`.
`(m.initial 3)` returns `{:count 0 :limit 3 :mode :counting}`.
The optional `note` is omitted from `init`, so it starts absent (`nil`).
`(m.initial 0)` fails the `requires` form and raises `capped-counter: init requirement 1 failed`.

### A boundary update

From `{:count 1 :limit 3 ...}`, an `:add` of 2 exactly fills the remaining room.
`add-below` needs `by < room`, so only `add-to-limit` is enabled, and the successor is `{:count 3 :limit 3 :mode :stopped :note "limit"}`.
An `:add` of 4 from zero also takes `add-to-limit`, which clamps `count` to the limit instead of adding.
The pair of guards splits the `by` axis at the room: `<` on one side, `>=` on the other.

### A disabled input

`{:type :add :by 0}` matches no guard, because both add actions need `by > 0`.
`(m.enabled s {:type :add :by 0})` returns `[]`, and `(m.step s {:type :add :by 0})` raises an error ending in `capped-counter: no action accepts input add`.
The caller's state table is unchanged.
Once stopped, `:add` and `:stop` are both disabled and `enabled` returns `[:reset]` for a reset.
A disabled input is not a transition: there is no "ignore" action unless the machine declares one.

### Omitted fields and optional values

`stop` writes only `mode` and `note`, so `count` and `limit` are copied from the pre-state.
`{:type :stop :why "manual"}` stores `"manual"`, and `{:type :stop}` leaves `note` absent because the optional input field is absent.
`reset` writes `:note nil` to clear the note.
Without that entry, the old note would be preserved, which the third [mutant](../examples/counter/mutants.tsv) shows: the model reports `inv_note_only_when_stopped` violated.

### Overlapping guards and determinism

The first mutant changes `add-below` to `(<= input.by (room state.count state.limit))`.
Now both add actions accept the exact remaining room.
On `(overlap.initial 2)` with `{:type :add :by 2}`, `enabled` returns `[:add-below :add-to-limit]`.
`step` silently takes the first match and returns `{:count 2 :limit 2 :mode :counting}`, a counting machine at its limit.

First-match dispatch makes `step` a function, but it does not make the machine deterministic.
It resolves the overlap by declaration order without reporting it, so reordering two actions can change behavior with no diagnostic.
Overlap is visible in two places only:

- `enabled` lists every accepting action, so a test can assert at most one name.
- The generated model checks `deterministic`: for every input in the check domain, at most one action is enabled.
  `make check-machines` reports this mutant as `deterministic violated`.

Neither check runs inside `step`.
The determinism check also permits zero matches, so it proves neither totality nor progress.

### Rejected forms

Each edit below is rejected before the macro expands, with the file and line of the statement and an exact message.
The test asserts the message for both the standalone elaborator and `require`.

| Edit to `machine.fnl` | Diagnostic |
| --- | --- |
| `stop` sets `:mode :paused` | `examples/counter/machine.fnl:28: field mode expects (enum :counting :stopped), got "paused"` |
| `reset` tests `(= state.mode :stoped)` | `examples/counter/machine.fnl:29: "stoped" is not one of (enum :counting :stopped)` |
| `room` uses `(/ limit count)` | `examples/counter/machine.fnl:19: operation / is not allowed in a machine expression` |
| `init` omits `:limit` | `examples/counter/machine.fnl:17: init must set field limit` |

Through `require`, Fennel wraps the diagnostic with the position of the `defmachine` form, for example `examples/counter/machine.fnl:9:0: Compile error: examples/counter/machine.fnl:28: field mode expects ...`.
Line numbers follow the checked-in source; the test derives them from the file, so the messages are exact for the current layout.

### Check the model

```sh
nix develop -c make check-machines MACHINES=examples/counter
```

This generates a Quint model from the machine and [`domain.fnl`](../examples/counter/domain.fnl), simulates it, proves the invariants with Apalache, checks the model against the tutorial's [fixture cases](#fixtures) and runs the three mutants.
Expected output ends with:

```text
ok   examples/counter: Apalache obligations of the generated model
ok   examples/counter: 14 fixture cases agree with the generated model
ok   examples/counter: negative control: a negated fixture case is reported violated
ok   examples/counter: mutant 1 (add-below also accepts the exact remaining room, overlapping add-to-limit) -> deterministic violated
ok   examples/counter: mutant 2 (add-to-limit overshoots instead of clamping to the limit) -> inv_count_in_range violated
ok   examples/counter: mutant 3 (reset omits the note, so the old note is preserved) -> inv_note_only_when_stopped violated
machines: 0 failed
```

Model results hold for the generated model within the domain: limits 1–3, counts 0–3, adds 0–4 and one free stop reason.
They are not observations of the compiled Lua, and they do not cover integers outside that domain.

## Language reference

### The machine form

A machine module imports the macro and ends with one `defmachine` form:

```fennel
(import-macros {: defmachine} :lemma-machines.macros)
(defmachine name statement ...)
```

The form expands to a table `{: name : initial : step : enabled : actions}`, so the module's value is the machine.
The compiled code requires nothing at run time.
`(machine-ir name statement ...)` from the same macro module expands to the normalized IR as a data literal, for tests that compare views of a machine.
[`verification/machines/check.fnl`](../verification/machines/check.fnl) and [`gen.fnl`](../verification/machines/gen.fnl) parse `machine.fnl` without compiling it and reject a file with more than one `defmachine` form.

### Statements

Statements may appear in any order, with one exception: a helper may call only helpers declared above it.

| Statement | Form | Rules |
| --- | --- | --- |
| `state` | `(state {:field type ...})` | Exactly one. Field names are keywords; `type` is reserved. |
| `input` | `(input :kind {:field type ...})` | One per input kind; every action names one. The kind is a keyword and unique. The field table may be omitted for an input with no fields. A field name used by several inputs must have the same type in each. `type` is reserved. |
| `init` | `(init [param type ...] (requires expr) ... {record})` | Exactly one. Zero or more `requires` forms come before the record. |
| `defn` | `(defn name [param type ...] expr)` | A pure helper with one expression body. Its result type is inferred. |
| `action` | `(action name :kind guard {record} (emit ...) ...)` | At least one, counting those inside `on`. The guard must be `bool`. The record is the update. Any `emit` forms come last. |
| `on` | `(on :kind condition body ...)` | Actions that share an input kind and a condition. See [decision trees](#decision-trees). |
| `output` | `(output :kind {:field type ...})` | Optional. One per kind of [output](#outputs), with the same field rules as `input`. |
| `invariant` | `(invariant name expr)` | Optional. A `bool` expression over `state` and helpers. |
| `const` | `(const name value)` | Optional. An `int` or `bool` known while compiling. See [fixed ranges](#fixed-ranges). |
| `checking` | `(checking statement ...)` | Optional, at most one. State, promises and laws that exist only while checking. See [checking blocks](#checking-blocks). |
| `for` | `(for [i low high ...] statement ...)` | Optional. Repeats `input`, `output`, `action`, `on` and `invariant` statements. |

Helper, action and invariant names share one namespace and must be unique.
Parameters and state fields are separate namespaces.
Any other statement head is rejected with `unknown machine statement <head>`.

### Decision trees

`on` groups actions that share an input kind and a condition.
Its body holds one or more of these forms, which may nest.

| Form | Meaning |
| --- | --- |
| `(action name guard {record} (emit ...) ...)` | An action whose guard adds to the enclosing conditions. The guard may be omitted. |
| `(choose c1 body1 c2 body2 ... :else body)` | The first branch whose condition holds. `:else` is optional and must come last. |
| `(let [name value ...] body ...)` | [Names](#local-names) available to every enclosed form. |

The elaborator rewrites each enclosed action to an ordinary one, in textual order.
Its guard joins the `on` condition, the enclosing branch conditions and its own guard with `and`, from the outside in.
A branch first requires the negation of every earlier condition in the same `choose`.
Negating a comparison or a `not` gives the opposite form, so `(= a b)` becomes `(not= a b)`.
The IR has no trace of the grouping.

```fennel
(on :reply (= state.phase :request)
  (choose
    (= input.stop :error) (action fail {:phase :failed})
    :else (action continue {:phase :poll})))
```

This declares the same machine as:

```fennel
(action fail :reply (and (= state.phase :request) (= input.stop :error)) {:phase :failed})
(action continue :reply (and (= state.phase :request) (not= input.stop :error)) {:phase :poll})
```

An input that matches no branch is disabled when there is no `:else`.
Two branches of one `choose` can never both be enabled, so the determinism check says nothing about whether their order was intended.
Separate actions in an `on` body stay independent, and the check still reports their overlap.
The [turn policy](../examples/turn/machine.fnl) uses `choose` for replies and separate actions elsewhere.

Print the rewritten machine to see the guards that run.

```sh
nix develop -c fennel scripts/machines/export.fnl --expand examples/turn/machine.fnl
```

### Fixed ranges

`(const n 4)` names an integer or boolean that is known while compiling.
Later constants may use earlier ones, and every other statement may use all of them.
A constant expression uses literals, constants, indices, arithmetic, comparisons, `and`, `or`, `not` and `if`.
A parameter or local name hides a constant with the same name.

`for` repeats what follows it for each integer from a constant low bound to a constant high bound, both included.
Several ranges nest from left to right, and a final `:when` keeps the combinations whose constant condition holds.

| Where `for` appears | What it produces |
| --- | --- |
| Among machine statements | One copy of each enclosed statement |
| In an `on` body or a `choose` branch | One copy of each enclosed form |
| As an operand of `and` or `or` | One operand per element, or none for an empty range |
| Anywhere else an expression may appear | An [array](#arrays) with one element per combination |

Input and output kinds, action names and invariant names may be written as a sequence.
Its strings and constant integers are joined with hyphens.

```fennel
(for [i 1 3 j 1 3 :when (not= i j)]
  (input [:join i :via j])
  (action [:do-join i :via j] [:join i :via j] guard {record}))
```

This declares six inputs from `join-1-via-2` to `join-3-via-2` and one action for each.
Two copies with the same name are rejected as duplicates.

An `if` whose condition is constant keeps only the chosen branch, so the other may use an index that would be out of range.
The elaborator removes every constant and `for`, so the IR and all backends see only the copies.
[`--expand`](#decision-trees) prints them.

### Arrays

`(array 3 int)` declares a field with three elements, numbered from 1.
The size is a positive constant and the element type is any type, including another array.
Arrays are allowed in `state`, inputs, outputs and helper parameters.
A helper returns one scalar, and `init` parameters are scalars.

| Form | Meaning |
| --- | --- |
| `(for [i 1 3] value)` | An array with a value for each index |
| `(at array index)` | The element at a constant index, which must be in range |
| `(at array index fallback)` | The element at any index, or `fallback` outside the range |
| `(put array index value)` | A copy with one element replaced. A computed index outside the range changes nothing. |
| `(= a b)`, `(not= a b)` | Comparison of every element of two arrays with the same size |
| `(count array)` | How many elements of a `bool` array are true |
| `(first [i 1 3] condition fallback)` | The first index whose condition holds, or `fallback`. The range may end with `:when`. |

A single value given to an array field or element fills it, so `{:mail 0}` clears every mailbox.
`at`, `put` and `for` are reserved in expressions, so a helper with one of these names cannot be called.

Each element becomes an ordinary scalar field.
`succ` declared as `(array 2 (array 3 int))` is stored as `succ1-1` to `succ2-3`, and `mail` declared as `(array 2 int)` as `mail1` and `mail2`.
Callers, traces, fixtures and models use these names.
A declaration whose expanded names collide is rejected.
An update writes only the elements that `put` could change.
A computed `at` becomes a call to a generated helper such as `at-3`, which counts as a helper in the shared namespace.
Arrays longer than 50 elements are read in blocks, and the [tests](../hosts/fennel/tests/array_test.fnl) compile one with 500.

There are no record values.
Use one array per attribute, as [Chord](../examples/chord/corrected.fnl) does for its peers, or an array of [records](#records-and-named-arrays).

### Records and named arrays

`(record line {:seq int :note (option int)})` names a group of fields.
Use the name, or the table itself, as a type in `state`, inputs, outputs and helper parameters.
Write a record as a table, where an omitted option is absent, and read a field with a dot, as in `state.head.seq`.
An update replaces a whole record.

An array may be indexed by names instead of numbers.

| Form | Meaning |
| --- | --- |
| `(array (enum :read :bash) int)` | One value for each name |
| `(set-of :read :bash)` | One `bool` for each name |
| `(at state.allowed :read)` | The element for a name |
| `(at state.allowed input.tool)` | The element for a computed name, with a fallback if the value could be another name |
| `(put state.allowed input.tool true)` | A copy with one element replaced |

Records and arrays disappear during elaboration, so they cost nothing at run time.
The generated code stores `state.head.seq` as `head-seq` and `(at state.allowed :read)` as `allowed-read`.

### Queues

`(queue int)` and `(queue line)` hold any number of items in order.
Items are scalars or records of scalars, and queues are allowed in `state`, outputs, helper parameters and helper results.

| Form | Meaning |
| --- | --- |
| `[]` | An empty queue |
| `(push queue item)` | A copy with an item at the end |
| `(remove queue index)` | A copy without one item, or the same queue if the index is outside it |
| `(length queue)` | The number of items |
| `(at queue index)` | The item as an option, or a record whose fields are all options |
| `(at queue index fallback)` | The item, or `fallback` if there is none |
| `(find [x queue] condition)` | The index of the first item for which the condition holds, or `0` |

`(remove queue 1)` takes the oldest item, and `(remove queue (find ...))` takes a matching one or nothing.
Queues cannot be compared with `=`.

A queue is an ordinary Lua list, and the generated code sets no limit on its length.
Changing a queue copies it, which takes time proportional to its length, and an unchanged queue is shared between the old and new state.
Do not modify a state you passed to a step or received from one.

The checkers do need a limit, and it belongs in the [domain](#numbers-and-check-domains), as for `int`.
A check says nothing about longer queues.
If the policy itself should refuse items, write a guard on `length`.

### Types

| Type | Values | Notes |
| --- | --- | --- |
| `int` | Lua integers | Literals must be integers; `1.5` is rejected. |
| `bool` | `true`, `false` | |
| `str` | Lua strings | Compared with `=` and `not=` only. |
| `(enum :a :b ...)` | the listed keywords, as strings | Values are deduplicated and sorted. |
| `(option T)` | absent or a `T` | `T` may not be an option. |

A keyword literal such as `:idle` has its own singleton type.
It may be stored in an enum that lists it or in a `str`.
An enum value may be stored in a wider enum or a `str`, but a `str` may not be stored in an enum.
Comparing an enum (or an option of one) with a literal it does not list is rejected, because it can never be equal.
Comparing a `str` with any literal is accepted.

### Expressions

Guards, updates, `requires`, helper bodies and invariants use the same closed set of forms.

| Form | Meaning |
| --- | --- |
| integer, boolean or keyword literal | a constant |
| `nil` | the absent value, for an option |
| `state.f` | a field of the pre-state; actions and invariants only |
| `input.f` | a field of the input; actions only, and only fields of the action's kind |
| a parameter name | an `init` or helper parameter, in that form only |
| `(and a b ...)`, `(or a b ...)` | two or more `bool` operands |
| `(not a)` | one `bool` operand |
| `(= a b)`, `(not= a b)` | two operands of related types |
| `(< a b)`, `(<= a b)`, `(> a b)`, `(>= a b)` | two `int` operands |
| `(+ a b)`, `(- a b)` | exactly two `int` operands |
| `(* a b)` | two `int` operands, at least one of them [constant](#fixed-ranges) |
| `(min a b ...)`, `(max a b ...)` | two or more `int` operands |
| `(if c1 v1 c2 v2 ... else)` | conditions with values and a mandatory final else |
| `(default opt value)` | the option's payload, or `value` when absent |
| `(some? opt)` | whether the option is present |
| `(helper arg ...)` | a `defn` helper call with the declared number of arguments |
| `(let [name value ...] body)` | `body` with each name standing for its value |
| `(for [i low high ...] value)` | an [array](#arrays), or operands of an enclosing `and` or `or` |
| `(at array index fallback)`, `(put array index value)` | an array element and an updated array |

Anything else is rejected, including `fn`, `do`, `set`, `tset`, `.`, `/`, `%`, unary `-`, table and sequence expressions, global functions and calls to other macros.
Validation happens before expansion, so a nested macro never runs.
The input tag is not readable: `input.type` is rejected because `type` is not a declared field.

### Local names

Each `let` name stands for its definition and may be used by later definitions in the same `let` and by the body.
A later definition may reuse a name, which hides the earlier one, a parameter or an outer `let`.
A definition keeps the scope in which it was written, so hiding a name does not change earlier definitions.

A definition used more than once is computed once per guard or step.
Expressions have no effects, so this matters only for cost and for overflow.
The checked macro computes a definition when it is first needed, so one that would overflow fails only on a path that uses it.
The native macro computes it up front and does not check for overflow.
Every definition is still type-checked.
Destructuring is not supported.

### Optional values

An option is absent (`nil` in Lua, `None` in the model) or present.
`false` is a present value of `(option bool)`: `(some? x)` is true for it and `(default x true)` returns `false`.
A non-option value is coerced into an option where one is expected, so `{:note "limit"}` stores a present string and `(= state.note "limit")` compares with a present value.
`nil` is the only way to write absent, and it is accepted only where an option is expected.
Comparing a non-option field with `nil`, such as `(= state.count nil)`, still elaborates because the comparison widens to an option, but it is always false.
Ordering comparisons and arithmetic reject options; unwrap them with `default` first.
`if` branches of an option type and a payload type join to the option type.

### Checked execution

Overflow is an evaluation failure in this language.
Every `+` and `-` must stay within signed 64-bit integers, even when a later operation would bring the result back in range.

`defmachine` compiles a fast path that skips this check and trusts its caller.
It gives the defined result when every argument is valid and no evaluated operation leaves that range.
Outside those conditions its integers wrap, and malformed data has no defined result.

For callers you do not control, import the checked macro under the same name.

```fennel
(import-macros {:defmachine-checked defmachine} :lemma-machines.macros)
```

The declaration, the module's fields and the results on valid data stay the same.
`initial`, `enabled`, `step` and `step-with-action` validate every argument before evaluating anything.
They raise a table with `failure` and `message` fields, which also prints as its message.

| `failure` | Meaning |
| --- | --- |
| `malformed` | A parameter, state or input has a missing, mistyped or undeclared field, or an unknown input kind |
| `requirement` | An `init` requirement is false |
| `disabled` | No action accepts a valid input |
| `evaluation` | An evaluated `+` or `-` overflows |

```lua
local ok, e = pcall(machine.step, state, input)
if not ok and e.failure == "disabled" then ... end
```

The generated Lua still requires nothing at run time.
The [tests](../hosts/fennel/tests/checked_test.fnl) compare it with the separate [portable adapter](../hosts/fennel/lua.fnl) on damaged and extreme data.

### Initialization

`init` declares typed parameters, `requires` conditions over those parameters and helpers, and a record for the initial state.
The record must set every non-option state field.
An omitted option field starts absent.
`init` cannot read `state` or `input`.
A machine with no parameters, `(init [] ...)`, is called as `(m.initial)`.
Its generated model defines `initOk` and `initial` as values and has no parameter domain, since Quint rejects an empty parameter list; a helper with no parameters becomes a value the same way.
[`nullary-init`](../verification/fixtures/nullary-init/machine.fnl) and [`nullary-single`](../verification/fixtures/nullary-single/machine.fnl) are checked examples.
`initial` checks each `requires` form in order with `assert` and raises `<name>: init requirement <k> failed` for the first false one.
It does not check parameter types.

### Valid inputs

An input is a table whose `type` field names a declared input kind.
It is valid when every field its kind declares holds a value of the declared type, where an option field may be `nil`.
Fields the kind does not declare are ignored.
The compiled code does not validate inputs: an unknown `type` is a disabled input, but a missing or mistyped field is the caller's error.
For example, `{:type :add}` raises a Lua comparison error, and `{:type :add :by 1.5}` is accepted and stores `1.5` in an `int` field.
The same applies to states passed to `step` and `enabled`: pass a state produced by `initial` or `step`, or one that matches the declared types.

### Guards and dispatch

An action is enabled for a state and input when the input's `type` equals the action's kind and its guard is true.
`(m.enabled state input)` returns the names of every enabled action in declaration order.
`(m.step state input)` evaluates guards in declaration order and applies the first enabled action.
When none is enabled, `step` raises `<name>: no action accepts input <type>`, prefixed by Lua's position for the generated code.
Guards are evaluated with Lua's short-circuiting `and`, and a guard is evaluated only for its own input kind.
`step` stops at the first match while `enabled` evaluates every guard of the kind, so an invalid input can raise in one and not the other.
First-match order is not a determinism argument; see [the tutorial](#overlapping-guards-and-determinism).

### Updates

An update record names the fields an action changes.
Every right-hand side reads the pre-state, so `{:x state.y :y state.x}` swaps two fields.
Fields the record omits are copied from the pre-state, including absent options.
An empty record `{}` copies every field.
An update may not name an undeclared field, and each value must fit its field's type.

### Outputs

A machine may declare the requests its host should perform and emit them from actions.

```fennel
(output :run-tools {})
(output :finish {:error (option str)})

(action execute :reply input.calls? {:phase :execute} (emit :run-tools))
(action fail :reply (not input.calls?) {:phase :failed} (emit :finish {:error "no calls"}))
```

`(emit :kind {record})` names a declared kind and sets its fields.
Every non-option field is required, and the record may be omitted when nothing needs to be set.
Each action emits its list in textual order, which may be empty or repeat a kind.
`when` makes emissions conditional and `for` repeats them, and the two may nest.

```fennel
(action free :free true {:busy false}
  (for [i 1 n]
    (when (at state.busy i) (emit :stopped {:worker i}))))
```

Fields are evaluated against the pre-state and input, like an update.

When a machine declares any output, `step` returns the successor and then a fresh list of outputs.
`step-with-action` returns the successor, the action name and the list.
Each output is a table whose `type` is its kind, as for inputs.
If evaluating any field fails, the call raises and returns nothing.
A machine without outputs returns exactly what it did before.
`initial` emits nothing, so the host starts any first request itself.

Outputs are data.
The host performs the effects and reports their results as later inputs.
[`turn-requests`](../examples/turn-requests/machine.fnl) adds requests to the turn policy, and its [test](../examples/turn-requests/requests_test.fnl) shows a lost request that leaves every state correct.

### Caller-owned data

`step` returns a fresh table holding exactly the declared state fields, even when the update is empty.
It never mutates its state or input argument and keeps no reference to either.
Undeclared fields on the caller's state are not carried into the successor.
Arrays and records are stored as scalar fields.
An unchanged [queue](#queues) is the same list in both states, so treat states as read-only.
`enabled` returns a fresh list.
The caller owns storage, sequencing, input validity and any I/O that follows a transition.

### Invariants

Invariants are specification only.
They are type-checked at elaboration, then emitted into the generated Quint model and never into the compiled step.
A Lua state that violates an invariant is not detected at run time.

### Checking blocks

A law often needs to know more than the shipped machine stores, such as what happened to each task when the machine keeps only a count.
A `checking` block adds that record without shipping it.

```fennel
(defmachine tickets
  (state {:open int :cap int})
  (input :take {:id int})
  (input :finish {:id int})
  (init [cap int] (requires (> cap 0)) {:open 0 : cap})
  (action take :take (< state.open state.cap) {:open (+ state.open 1)})
  (action finish :finish (> state.open 0) {:open (- state.open 1)})
  (checking
    (state {:held (array 2 bool)})
    (init (requires (<= cap 2)) {:held false})
    (assume :take (not (at state.held input.id true)))
    (assume :finish (at state.held input.id false))
    (track :take {:held (put state.held input.id true)})
    (track :finish {:held (put state.held input.id false)})
    (invariant counts-held (= state.open (count (for [i 1 2] (at state.held i)))))))
```

| Statement in the block | Meaning |
| --- | --- |
| `(state {...})` | Fields that exist only while checking, with names the machine does not use |
| `(init (requires expr) ... {record})` | Their first values, from the machine's parameters, which are not listed again. A `requires` limits the runs checked. |
| `(assume :kind expr)` | What the caller promises about an input. Several for one kind must all hold. |
| `(track :kind {record})` | How those fields change when the machine accepts the input, whichever action takes it |
| `input`, `action`, `on` | Events that are not calls to the machine. Their actions change only the block's fields. |
| `const`, `record`, `defn`, `invariant`, `for` | As outside. An invariant may read every field. |

The machine is elaborated as if the block were absent, so nothing in it can read the block or depend on it.
The generated code and the portable IR are the same with and without the block, although an error inside it still fails the build.
Tools that explore a machine, check its companion or generate a model use the machine with its block.
There, an input is accepted when its assumption and the action's guard both hold, and the updates of both apply to the same earlier state.

An assumption can hide a fault by leaving out the call that shows it.
`lemma-check` reports how many starts and calls are left out.
It fails when an input is never accepted, or when every use of an action is left out.
`lemma-verify`, Quint and TLC do not report this, so run `lemma-check` too.
Calls that are left out are still compared between the compiled code and the interpreter.
A block describes one way to call the machine.
To check several, use separate systems with [`--refines`](#checking-without-a-solver).

Fennel and Hy share this form, and [TypeScript](../hosts/typescript/README.md#checking-blocks) has a typed one.
An export leaves the block out, and `--checked` exports the machine with it, as ordinary [portable IR](../ir/README.md).

The assumptions are part of the evidence, not of the program.
Nothing tests that a real caller keeps them, so cover them with tests of that caller.
`track` sees the state before the call and the input, but not which action took it.

### Finite progress checks

[Finite refinement](preservation.md#direct-refinement-and-state-projection) compares the results of completed calls under identity or explicit state and label mappings.

Write `defenvironment`, `defproperty` and `verify` in a separate [verification companion](verification-grammar.md).
Run `nix develop -c make verify` for native checking and `nix develop -c make verify-tlc` for comparison with TLC.
State properties use the invariant expression scope plus temporal operators.
The [transition and terminal forms](verification-grammar.md#transition-and-terminal-checks) check accepted decisions and distinguish allowed termination from unexpected deadlock.

A separate [Fennel table](progress.md) specifies eventual stability, excluded input tags, fairness and optional scheduling for byte-valued example machines with nullary initialization and inputs.
The verification tools consume it alongside the machine.
It adds no forms to `defmachine` or the portable IR.

## What happens where

| Stage | When | What it catches | How it reports |
| --- | --- | --- | --- |
| Elaboration | macro expansion (`require`) or the standalone parse in `check.fnl` and `gen.fnl` | forms outside the language, type errors, unknown names, missing or duplicate declarations, missing init fields | `<file>:<line>: <message>`, before any code runs |
| Model generation | `check-machines`, `gen.fnl`, or tests that call `quint.model` | missing domain entries, names that do not translate to Quint, unsupported string characters | an error naming the field or name |
| Run time | `initial`, `step`, `enabled` | a false `requires`, a disabled input | a raised error; `enabled` returns `[]` |
| Model checking | `check-machines` | invariant violations, overlapping guards (`deterministic`), non-inductive invariants | Quint and Apalache results within the domain |

The `<line>` of an elaboration diagnostic is that of the innermost list or symbol around the problem.
Literals carry no position, so an error about one reports the innermost list around it, such as the comparison it appears in.
A literal or type error directly inside a record has no such list, so it reports the enclosing statement's line.
Errors about the whole machine, such as `missing init` or conflicting input field types, report the line of the machine name.

Common elaboration messages, with `<...>` for the specific names:

- `operation <op> is not allowed in a machine expression`
- `unknown name <name>`, `undeclared state field <f>`, `input <kind> has no field <f>`
- `state is not available here`, `input is not available here`
- `field <f> expects <type>, got <type>`, `<op> expects <type>, got <type>`, `cannot compare <type> with <type>`
- `"<literal>" is not one of (enum ...)`
- `only integers are supported`
- `if needs condition/value pairs and a final else`, `<op> takes two operands`, `and needs at least two operands`
- `action <name> uses undeclared input <kind>`, `update sets undeclared field <f>`
- `init must set field <f>`, `missing state declaration`, `missing init`, `a machine needs an action`
- `duplicate name <name>`, `duplicate input <kind>`, `duplicate init`, `duplicate state declaration`
- `state field <f> exists only while checking`, `update sets <f>, which exists only while checking`
- `action <name> may not handle <kind>, an input of the machine; use assume or track`
- `input field <f> has different types in different inputs`, `nested options are not supported`

[`ir_test.fnl`](../hosts/fennel/tests/ir_test.fnl) covers the library's rejections.

## Numbers and check domains

The default compiled step uses Lua 5.4 integer arithmetic, which wraps on overflow instead of [failing](#checked-execution): `math.maxinteger + 1` is `math.mininteger`.
Quint's `int`, and Apalache's encoding of it, are unbounded mathematical integers.
The default Lua macro does not check that range at run time.
The [arithmetic profiles](semantics.md#arithmetic-profiles) give examples where an intermediate overflows even though the final mathematical result fits.
Floats are rejected as literals but not as input or parameter values (see [valid inputs](#valid-inputs)).

The generated model is checked over a finite domain from `domain.fnl`:

| Key | Shape | Required for |
| --- | --- | --- |
| `:params` | `{name [values]}` | every `init` parameter; an option parameter also gets absent |
| `:state` | `{field [lo hi]}` or `{field ["strings"]}` | every `int` state field, including options, where an array's name covers all its elements; a `str` field ranges over its listed strings plus the literals the machine stores in it, so its entry is needed only for values that come from inputs or parameters |
| `:input` | `{field [lo hi]}` or `{field ["strings"]}` | every `int` and `str` input field, including options of them |
| `:steps` | integer, default 10 | the simulation and bounded-check depth |

`bool` and enum fields need no entry.
The model's `INPUTS` is every combination of input field values in the domain.
A typed state is any combination of the state field values, which the model keeps as one set per field, such as `S_count`.
The [native domain builder](exploration.md#search-contract) reports the full state count as a Lua integer when it fits and as exact decimal text otherwise.
Simulation and the bounded check start from every initial parameter choice and apply inputs from `INPUTS`; state values may leave those sets there without failing.
The inductive check also requires every successor of a typed state that satisfies the invariants to be typed as well.
So an integer field needs an invariant that bounds it, as `count-in-range` does for `count`.

### Queues and unlimited runs in a domain

Bound a queue by its length and by each field of its items, and call the item of a scalar queue `:item`.

```fennel
{:stop-outside true
 :state {:waiting {:length [0 2] :seq [0 3] :note [5 5]}
         :recent {:length [0 1] :item [0 3]}}}
```

A run that leaves the domain normally fails the check.
A policy without a limit always can, so `:stop-outside true` accepts it.
The step that leaves is still checked, along with the invariants of the state it reaches, but nothing beyond that state is explored.
Such a check cannot decide what happens eventually, so companions reject those rules there.

## Unsupported

These are not part of the language today:

- multiplication of two non-constant values, division, modulo, unary minus, bit operations and string operations other than equality;
- ordering comparisons on strings, enums, booleans or options;
- maps with open-ended keys, nested options, options of records, queues inside queues or as inputs, and records, arrays or queues as `init` parameters;
- records or arrays as helper results;
- recursion, loops over anything but [fixed ranges](#fixed-ranges) and `find`, and higher-order functions;
- reading the input tag in a guard, or reading another input kind's fields;
- effects, nondeterministic choice or composition of machines;
- run-time checks of invariants;
- names that do not translate to Quint (after `-` becomes `_`, `?` becomes `_p` and `!` becomes `_x`, a name must be a letter followed by letters, digits and `_`), two names that translate to the same Quint name, and strings containing `"`, `\` or a newline in the model.

The [design note](extensions.md) describes proposals outside the shipped language.

## Authoring and verification workflow

Put each machine in its own directory under `examples/<name>/`.

| File | Required | Purpose |
| --- | --- | --- |
| `machine.fnl` | yes | One `defmachine` form. |
| `domain.fnl` | yes, for `check-machines` | The finite check domain. |
| `mutants.tsv` | no | Tab-separated `from`, `to`, `expect`, `description` rows. `expect` names a generated invariant (`deterministic`, `inv_<name>` with `-` as `_`, `allInvariants`) that must be violated. `survives` means that no reachable state violates one. `induction` means the same, but the induction must fail. |
| `*_test.fnl` | recommended | Busted tests of the compiled machine. |

Commands, from cheapest to most thorough:

```sh
make test TESTS=examples/<name>       # compiled-Lua tests only
make check-machine-fixtures                # the fixtures on both backends and the differential replay
make test                                  # the fast suite, including verification tests
nix develop -c make check-machines         # library and machine tests, then the model workflow
nix develop -c make check-machines MACHINES=examples/<name>
MACHINES_VERIFY=0 nix develop -c make check-machines   # skip the Apalache proofs
fennel verification/machines/gen.fnl examples/<name>/machine.fnl examples/<name>/domain.fnl <out-dir>
```

`make check-machines` runs the Busted tests and [fixtures](#fixtures) before checking generated models.
Its model step discovers direct declarations in `examples/*/machine.fnl` and `verification/fixtures/*/machine.fnl` unless `MACHINES` is set, and fails a machine without `domain.fnl`.
The [Chord family](../examples/chord/README.md) checks its declarations at several sizes and runs through `make examples EXAMPLE=chord`.
For each direct machine it generates a model, simulates every invariant, proves the invariants inductive and bounded with Apalache, checks the model against the machine's fixture cases and checks each mutant.
It needs `quint` and `apalache-mc` from `nix develop`, and is not part of `make check`.
Generated models are temporary and never checked in.

A generated model and the compiled step come from the same source, so they share any mistake in it.
Keep an independent expectation, such as handwritten tests of the behavior you intend, as the [pilot findings](https://github.com/acmiyaguchi/fen/blob/f178cbff62e47bb05a7081be3b78a2abf03700eb/docs/executable-machines.md#findings) explain.

## Using the library outside this repository

`make install` copies the macro module, its compile-time dependencies and a GNU Make include into a LuaRocks-style module tree.
The layout supports a private checkout, a vendored copy or a Nix derivation.

```sh
make install PREFIX="$HOME/.local"
```

| Installed file | Role |
| --- | --- |
| `$PREFIX/share/lua/5.4/lemma-machines/macros.fnl` | `defmachine`, `defmachine-checked` and `machine-ir` |
| `$PREFIX/share/lua/5.4/lemma-machines/ir.fnl` | the elaborator, required by the macros at compile time |
| `$PREFIX/share/lua/5.4/lemma-machines/fennel.fnl` | the emitter, required by the macros at compile time |
| `$PREFIX/share/lua/5.4/lemma-machines/build.mk` | [GNU Make rule](../hosts/fennel/package/build.mk.in) with the installed compiler dependencies |

`share/lua/<version>` is where LuaRocks puts Lua modules, so one search-path entry covers the library and any other installed Fennel sources.
The base installation excludes the verification tools and the reference interpreter.
The installer honors `DESTDIR` and `LUA_VERSION` (default `5.4`).
Run `make uninstall` with the same settings to remove the files.

In an unrelated directory, place the [counter](../examples/counter/machine.fnl) in `counter.fnl` and create a Makefile.

```make
LM_LIB ?= /usr/local/share/lua/5.4
include $(LM_LIB)/lemma-machines/build.mk
$(eval $(call lemma_machine,counter.lua,counter.fnl))
```

Pass the directory containing `lemma-machines/` to Make.

```sh
make LM_LIB="$HOME/.local/share/lua/5.4" counter.lua
lua -e 'local m = require("counter"); print(m.initial(3).count)'
```

The `lemma_machine` arguments are the desired output and the trusted source, in that order.
Use one call per output and ordinary Make paths without whitespace or Make metacharacters.
The rule creates parent directories and resolves the macro path relative to the installed include.
Override `FENNEL` to select a different compiler executable.
The generated Lua contains the expanded `initial`, `enabled` and `step` functions and requires nothing, so it runs under plain Lua 5.4 without Fennel, the library or any solver.

### Invalidation

Generated Lua is a snapshot of the macro expansion.
Run Make again after editing a machine or installing a new compiler.
Make compares the output's modification time with the machine, the installed rule and all its macro dependencies.
Use `make -B` for a forced rebuild when switching compiler executables or restoring files with older timestamps.
The rule compiles to a unique temporary file beside the destination and renames it on success.
On failure it removes that file, reports a failing status and preserves the last successful output.

`defn` helpers live in the machine source, so the machine file prerequisite already covers them.
Fennel's runtime loader (`fennel.install` with `require`) recompiles on each load and has no stale output, but then the program needs Fennel and the library at run time.

[`consumer-test.sh`](../hosts/fennel/package/consumer-test.sh), run by `make check-package` and `make check`, exercises this layout.
It installs into a temporary prefix, compiles a counter from a temporary directory outside the checkout and fails if the compile succeeds without the installed macro path.
It runs the output under `lua` with only that directory on `package.path`, checks the capped result, the unchanged initial state and the run-time errors, and checks that `fennel` and the library cannot be loaded.
It then edits the installed emitter, shows that the existing Lua still carries the old behavior, that `make -q` reports it out of date, and that the rebuild picks up the edit.
It also breaks and repairs the source, checks the previous output byte for byte after failure and runs the rebuilt module after uninstalling the compiler sources.

### Checking an external project

Install the [verification command](../verification/package/lemma-verify) from the repository root.
The optional installation uses `bin/` and `libexec/lemma-machines/` under the chosen prefix.
It leaves the Lua search path and the compilation rule unchanged.
It requires Fennel for generation, Quint for simulation, and Apalache and Bash with TCP redirections for verification.
You can use the pinned tools by entering `nix develop` before changing directories.

```sh
prefix=$(mktemp -d)
app=$(mktemp -d)
make install-verifier PREFIX="$prefix"
cp hosts/fennel/package/counter/counter.fnl "$app/ticks.fnl"
cp hosts/fennel/package/counter/domain.fnl "$app/bounds.fnl"
cd "$app"
"$prefix/bin/lemma-verify" ticks.fnl bounds.fnl
```

The two arguments are explicit paths to a trusted file with one top-level `defmachine` and a trusted Fennel domain table.
The [generator](../verification/machines/gen.fnl) elaborates the declaration and evaluates the domain file.
Run the command from any directory with absolute or relative paths.
No fixtures, naming convention or source checkout are required in the application.
Use `make uninstall-verifier PREFIX="$prefix"` from the checkout to remove the optional tool.

| Mode | Invocation after `lemma-verify` |
| --- | --- |
| Write the Quint module to standard output | `--generate-only ticks.fnl bounds.fnl > ticks.qnt` |
| Save the module and both check manifests | `--generate-only --out generated ticks.fnl bounds.fnl` |
| Sample the generated model | `--simulate-only ticks.fnl bounds.fnl` |
| Run every check and save the inputs to the checkers | `--out generated ticks.fnl bounds.fnl` |

Checks always run in a fresh temporary directory.
`--out DIR` copies `model.qnt`, `checks.tsv` and `verify.tsv` there before checking, replacing files with those names.
Other files in that destination have no effect on the checks.

In the [example domain](../hosts/fennel/package/counter/domain.fnl), the initial limit is one or two, state counts range from zero to two and `tick` is the only input.
The [simulation runner](../verification/quint/scripts/check.fnl) samples 2,000 runs by default up to the declared depth.
The [proof runner](../verification/quint/scripts/verify.fnl) separately checks paths up to three steps from initialization and checks initialization and one-step preservation of the inductive invariant over the finite state domain.
Set a positive `:steps` in the domain to choose the bounded depth (default 10).
`SPEC_STEPS` overrides only simulation depth and `SPEC_PROOF_SAMPLES` sets its sample budget.
The external command starts one Apalache server by default.
Use `SPEC_VERIFY_JOBS` for additional servers.
The proof runner starts at most one server per obligation and checks that each local port accepts connections before invoking Quint.
Each run picks a free range of consecutive local ports, so several can run at once.
Set `SPEC_VERIFY_PORT` to choose the first port yourself.
Set `QUINT` and `APALACHE` to executable names or absolute paths to select tools.

Skipped checks are explicit.
A counterexample, missing requested tool, unsupported model, timeout or other tool error returns a failing status.
The [external test](../verification/package/verifier-test.sh) replaces `n ≤ limit` with `n < limit` and requires a counterexample in all three checks.
Run `make check-package` for the solver-free consumer and `make check-package-models` for the solver exercise.
The model results apply to the stated domain and leave compiler correctness and application behavior unverified.

### Checking without a solver

`make install-verifier` also installs `lemma-check`, which needs only Fennel.

```sh
lemma-check system.fnl domain.fnl --properties verify.fnl --refines refine.fnl
```

It explores every state reachable within the domain, including any [checking block](#checking-blocks).
In each one it checks the invariants, that no input enables two actions, and that the compiled Lua agrees with the reference interpreter.
The machine may also be portable IR that any host exported, here from Hy.

```sh
python -m lemma export policy.hy > policy.ir
python -m lemma export --checked policy.hy > checked.ir
lemma-check policy.ir domain.fnl --checked checked.ir
```

Export both files again after a change.
The [pair check](../verification/reference/checked.fnl) compares assignments to shipped fields in both exports, including fields left unchanged.
Additional actions must handle new inputs, write only to checking fields and emit no outputs.
It tests Lua generated from that IR, not the Python or JavaScript a host runs.
A companion for exported IR names array elements by their flat names, such as `held1`.

`--properties` checks a [companion](verification-grammar.md), including eventual behavior.
`--refines` checks that each step of this machine is also a step of the machine you ship.
Its file is a trusted Fennel table.

| Key | Meaning |
| --- | --- |
| `:policy` | Path of the shipped machine, relative to this file |
| `:state` | Function from a state to the policy's state |
| `:call` | Function from the input and the states before and after to the policy's input, or `nil` if the policy is not called |
| `:initial` | Optional function from the parameters to the policy's parameters |
| `:outputs` | Optional function from the outputs to the policy's outputs |

The [batch example](../examples/batch/README.md) uses a checking block and a companion, [`refine.fnl`](../verification/fixtures/batch-system/refine.fnl) shows a refinement, and the [mailbox](../examples/mailbox/README.md) checks a policy without limits.
A pass covers the given domain only.

### Generating standalone Fennel

The installed `lemma-machines.standalone` module exposes `generate(form, helpers)`.
`form` is the parsed `defmachine` form, and `helpers` is an optional sequence of source-declared helper names as strings.
The result is a Fennel module that returns `initial`, `step` and the selected helpers, without any runtime dependency on lemma-machines.
It preserves their dependencies and the regular `step` return values, including outputs when declared.
Only runtime dependencies of those exports are generated.
Checking-only state and helpers are omitted, and a missing or checking-only helper raises an error.
The compiler package and Fennel are needed when generating, and Fennel is needed to compile the resulting source to Lua.
Treat machine sources as trusted input.

The following Fennel generator uses the installed compiler on `fennel.path`.

```fennel
(local fennel (require :fennel))
(local standalone (require :lemma-machines.standalone))
(local source (with-open [f (assert (io.open "machine.fnl" :rb))] (f:read :*a)))
(var machine nil)
(each [ok form (fennel.parser source "machine.fnl")]
  (assert ok "invalid Fennel")
  (when (and (fennel.list? form) (= (tostring (. form 1)) "defmachine"))
    (assert (not machine) "more than one machine")
    (set machine form)))
(assert machine "no machine")
(local output (standalone.generate machine ["settle"]))
(with-open [f (assert (io.open "generated.fnl" :wb))] (f:write output))
```

Generation is repeatable for the same source and helper list with the same compiler version.
Consumers own any formatting, file headers, reload policy and build dependencies.
The generated code is unchecked, just like `defmachine`, and must not be used as a replacement for `defmachine-checked` input validation.

## Fixtures

The fixture corpus in [`verification/fixtures/`](../verification/fixtures/) encodes this page as handwritten cases.
Each expectation is written from the reference, never captured from a run, so a fixture can disagree with the compiled code.
The cases are Fennel data, readable without running anything.

| Path | Contents |
| --- | --- |
| `cases/*.fnl` | The corpus, one file per topic: initialization, updates, options, guards (disabled and overlapping), terminal states, numeric boundaries, steering reset and invalid source. |
| `machines/*.fnl` | Small shared fixture machines; cases may also use the counter, the turn policy or the Quint shape regressions under `verification/fixtures/` (`shape-control`, `nullary-init`, `single-field`, `nullary-single`). |
| `negative/corrupted.fnl` | A deliberately wrong expectation that must fail. |
| `runner.fnl` | The runner and its backends. |
| `fixtures_test.fnl` | Busted tests of the corpus and the negative controls. |

A case file returns `{:category ... :machine ... :cases [...]}`; the file's `:category` and `:machine` apply to every case that omits them.
A case has a unique `:id`, and its machine is a `:machine` path or an inline `:source`.
An inline source omits the `import-macros` line, which the runner prepends on line 1, so its line numbers are those of the string.
It then takes one of three shapes:

| Shape | Fields | Expectation |
| --- | --- | --- |
| initialization | `:init [args]`, then `:post` or `:raises` | `initial` returns exactly `:post`, or raises a message ending in `:raises`. A missing trailing argument is `nil`. |
| transition | `:pre`, `:input`, `:enabled`, then `:post` or `:raises` | `enabled` returns exactly `:enabled` and `step` returns exactly `:post` or raises a message ending in `:raises`. |
| invalid source | `:source`, `:diagnostic` | Compiling fails with exactly `:diagnostic`, as `<file>:<line>: <message>`, where the file is the case id plus `.fnl`. |

Successor states are compared field by field, so a field missing from `:post` must be absent, and integer and float values differ.
`:absent [fields]` states the same for the reader.
`:enabled :raises` and `:raises true` accept any error, for inputs that are the caller's error.
The runner passes fresh copies of `:pre` and `:input` to every transition, then requires both to be unchanged and the successor to be a different table.

Every initialization and transition case sets `:quint-domain?`.
It is `true` when the generated Quint model's `initial`, `accepts` and `successor` can express the case and must agree with it.
The machine must translate to Quint, every value must have its declared type, and every integer, including intermediate sums, must lie inside the machine's `domain.fnl` bounds where it has one.
Inside those bounds Lua and Quint integers coincide; that is what an agreed numeric boundary means.
A case set to `false` gives a `:why`, such as integer wraparound, a float input or undeclared fields.
Model results do not cover those cases.
The runner does not run Quint.
`make models` does: for a machine with a `domain.fnl`, every non-pending case with `:quint-domain? true` and a `:machine` path to it becomes a claim about the generated model's pure definitions, written with [`quint.expectation`](../verification/quint/quint.fnl).
An initialization claims `initOk` and `initial`, or `not(initOk)` for a case that raises.
A transition claims each listed action's guard, `enabledCount`, `actionOf` and `successor`; a rejection claims no enabled action.
All claims must hold, and the first one negated must be reported violated, so the check cannot pass vacuously.

To add a case, read the relevant section of this page, write the expected result by hand and run:

```sh
make check-machine-fixtures
nix develop -c make check-machine-fixtures
```

`fennel verification/machines/fixtures.fnl [case-file ...]` runs selected files only, without the negative controls.
`--backend compiled` or `--backend interpreter` selects one backend; the default runs both.
A failure prints the case id, the first differing path (such as `post.refusals` or `enabled[2]`), the expected and actual values, the pre-state and the input.
The interpreter backend adds the deciding action's `<file>:<line>`, and a `step: disabled` line when no action was enabled.
A failure caused by the fixture itself, such as an unreadable machine, a source that does not compile or data outside the declared types, adds `kind: malformed fixture`.
A disabled step is a valid rejection, so a case that expected a successor there is an ordinary mismatch.
If the reference turns out to be wrong for a case, keep the case, add `:pending "<reason>"` and record the gap; a pending case that starts passing fails the run.

The full command also runs two negative controls, which must fail.
The corrupted expectation must fail at `post.a`.
The steering mutant from [`examples/turn/mutants.tsv`](../examples/turn/mutants.tsv), which no generated invariant catches, is applied to the turn source, and the corpus must fail only at `post.refusals`.

The runner calls a backend through `prepare`, `initial` and `transition`, described at the top of [`runner.fnl`](../verification/fixtures/runner.fnl).
`runner.backends.compiled` compiles each machine through the `defmachine` macro.
`runner.backends.interpreter` evaluates the elaborated IR with the [reference interpreter](#reference-interpreter).

## Reference interpreter

[`verification/reference/interpreter.fnl`](../verification/reference/interpreter.fnl) evaluates the IR the elaborator produces, directly ([#731](https://github.com/acmiyaguchi/fen/issues/731)).
It covers initialization with `requires`, guards, every expression form, helper calls, enabled actions and snapshot updates.
It never calls the Fennel emitter, compiles a generated expression or runs Quint.
It is development tooling under `verification/reference/`, and production code never requires it.

Values follow the compiled code's Lua semantics, so the two can be compared on any input.
`and` and `or` return an operand, guards test truthiness, arithmetic wraps and a missing input field raises where Lua raises.
The init requirement message is identical.
The no-match message has the same text without Lua's position prefix, which the fixtures' suffix match and the differential both ignore.
Replay distinguishes disabled steps and failed requirements by their specified messages.
It reports evaluation errors even if both sides raise. For malformed data the missing-number comparison may name nil and number in either order.
Each backend receives independent copies of initialization arguments, state and input. Replay checks all three for mutation.

`interp.analyse` returns every enabled action, the first-match selection, an overlap flag and whether the input was disabled, so an overlap is reported apart from the action the runtime takes.
`interp.shape-problem` says why a state or input lies outside the declared types; an input whose `type` names no declared kind is a valid, disabled input.
Every case it flags must be outside the Quint domain, which `fixtures.fnl` checks.

### Differential replay

[`verification/replay/differential.fnl`](../verification/replay/differential.fnl) runs the interpreter and the compiled Fennel side by side and compares enabled lists, selected actions, successors and rejections.
The compiled `step-with-action` returns the successor and the name from the branch actually taken. The public `step` keeps only the successor.
Run `nix develop -c fennel verification/machines/fixtures.fnl --replay-emitter` to isolate the corrupted emitter. A successful control prints the expected mismatch and exits zero.
It replays every pre-state of a machine's cases with every input of that machine's cases, and every init case's arguments.
It also explores the turn machine breadth-first from limits 1, 2, 3 and 7 with every tool choice, offering every input of [`examples/turn/space.fnl`](../examples/turn/space.fnl) in every reachable state.
The first mismatch prints the path, both values, the interpreter's deciding action as `<file>:<line>`, the pre-state and the input.

One command runs the corpus on both backends, the differential and every negative control, with no solver:

```sh
make check-machine-fixtures      # or: fennel verification/machines/fixtures.fnl
```

Two controls show what each check can see:

- An emitter-only mutation: `differential.emitted-backend` evaluates the emitter's forms with `<=` emitted as `<`.
  The source, the IR and the interpreter are unchanged, and the differential reports the first mismatch at `refuse-cap` on `examples/turn/machine.fnl:63`.
- A shared source defect: the steering mutant from `mutants.tsv` changes the turn source.
  Both backends agree on it, so the differential stays silent, and only the handwritten steering fixtures fail.

The [steering contract](steering-contract.md) in [`examples/turn/contract.fnl`](../examples/turn/contract.fnl) also rejects that mutant.
It checks a single transition rule against every transition of the same bounded turn exploration, on both backends.
Its Busted test runs in `make check`.

To reproduce one failure without a solver, run one case file on one backend, for example the deliberately corrupted expectation:

```sh
fennel verification/machines/fixtures.fnl --backend interpreter verification/fixtures/negative/corrupted.fnl
```

It prints `first difference at post.a`, the deciding action `registers.fnl:14 (action swap)` and the pre-state.
A differential mismatch is reproduced the same way, by calling `interp.analyse` on the printed pre-state and input.

Both backends share the parser and the elaborator, [`ir.fnl`](../hosts/fennel/src/lemma-machines/ir.fnl).
An elaboration mistake, such as a wrong type or a misread form, reaches both identically and is invisible to the differential.
The differential checks the emitter, the macro path and the interpreter's evaluation against each other; only the handwritten fixtures check the meaning of the source.
The existing Quint and Apalache evidence from `check-machines` is retained and unchanged.

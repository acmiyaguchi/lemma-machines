# Typing and evaluating machine expressions

These rules describe the shared Fennel and Hy fragment of [portable IR v1](../ir/README.md).
[Elaboration](elaboration.md) describes the declaration records and the spelling of literals.
The implementation references are the [Fennel elaborator](../hosts/fennel/src/lemma-machines/ir.fnl), [Hy reader](../hosts/python/lemma/frontend.py) and [portable checker](../hosts/python/lemma/schema.py).
The [conformance cases](../conformance/README.md#shared-cases) exercise the rules against independent expectations.
The [TypeScript reader](../hosts/typescript/README.md#what-is-captured) lowers its supported syntax to the same typed expressions.
In particular, `p ? x : y` evaluates only the selected branch, while `defaultValue(v, fallback)` evaluates both arguments.
The reader rejects `??` because it would skip the fallback when the option is present.

## Typing environments

Write `Γ ⊢ e ⇒ t` when the expression has inferred type `t`.
Write `Γ ⊢ e ⇐ t` when it can be used at a site expecting `t`.
Γ contains separate maps for parameters, state fields, input fields and helper signatures.
An unavailable map is empty.
A lookup must succeed in its own map.
Host globals, methods and computed field names have no rule.

| Site | Parameters | State | Input | Helpers | Required result |
| --- | --- | --- | --- | --- | --- |
| Helper body | Its own | — | — | Earlier helpers | Inferred |
| Initialization requirement | Init parameters | — | — | All | bool |
| Initialization assignment | Init parameters | — | — | All | Declared field type |
| Action guard | — | All | Its variant only | All | bool |
| Action assignment | — | All | Its variant only | All | Declared field type |
| Invariant | — | All | — | All | bool |

The input tag selects a variant before guard evaluation.
The reserved field `type` cannot be declared or read as a machine field.

### Joins and assignments

Write `lit(s)` for the singleton string type, `enum(S)` for a nonempty finite string set, `?T` for an option and `none` for untyped absence.
Only `int`, `bool`, `str`, enumerations and a single option layer are declaration types.
The partial join `A ⊔ B` is computed in this order.

1. Equal types keep their type, including two identical singletons or two occurrences of `none`.
2. Joining `none` with a different type adds an option layer unless that type already has one.
3. When either type is optional, strip one layer from each optional operand, join the payloads and restore one layer.
   An undefined payload join fails.
4. Two string types join to `str` if either is `str`.
   Otherwise take the union of their members as an enum, with a singleton contributing its one value.
5. All remaining pairs fail, including `int` and `bool`.

Checking `e ⇐ T` starts by inferring its type `A`.
Equal types pass.
A singleton fits an enum containing its value, and an enum fits another enum containing all its members.
All string types fit `str`.
These widenings keep the expression's original type on the node.
For an optional target `?T`, untyped absence becomes a typed `none`, an optional value checks by payload assignability, and an assignable scalar becomes `some(e)` of type `?T`.
An optional value never implicitly loses its option layer.
No rule converts a number to a boolean.

### Expression rules

Infer all operands, including unselected branches, before accepting an expression.
Built-in operators use the following arities and checks.

| Form | Premises | Result |
| --- | --- | --- |
| Integer, boolean, string or keyword | Literal in the host syntax | `int`, `bool` or `lit(s)` respectively |
| Fennel `nil` or Hy `None` | No operands | `none` before contextual typing |
| `x`, `state.f`, `input.f` | Corresponding Γ lookup succeeds | Declared type |
| `(and …)`, `(or …)` | At least two booleans | `bool` |
| `(not e)` | One boolean | `bool` |
| `(+ a b)`, `(- a b)` | Two integers | `int` |
| `<`, `<=`, `>`, `>=` | Two integers | `bool` |
| `=`, `not=` | Two operands pass the comparison rule below | `bool` |
| `(if c₁ e₁ … cₙ eₙ d)` | At least one pair, boolean conditions and a final fallback | Fold the join over all values including `d` and check each against that join |
| `(some? o)` | `o ⇒ ?T` | `bool` |
| `(default o d)` | `o ⇒ ?T` and `d ⇐ T` | `T` |
| `(h e₁ … eₙ)` | Visible helper with exactly n parameters and each `eᵢ ⇐ Tᵢ` in position | Inferred result of `h` |

For equality, compute the join of the two types and reject an undefined join or `none`.
In either direction, when one side is an enum or optional enum and the other is a singleton string, the literal must belong to that enum.
Check both operands against the join, including option lifts.
Two enum variables with disjoint value sets still have a join.
The special membership check catches misspelled literals.
For example, `(= state.mode :stoped)` fails while `(= state.count nil)` lifts the integer and always evaluates to false.
Two bare absences cannot be compared.

### Worked type checks

The paired [Fennel](../ir/fixtures/probe/machine.fnl) and [Hy](../ir/fixtures/probe/machine.hy) probes declare `keep` only on the `classify` variant.

- In `(if input.keep false nil)`, the condition looks up as `bool`.
  The join `bool ⊔ none = ?bool` inserts `some(false)` and a typed `none`.
  The expression fits `flag`.
  The Hy spelling `(if input.keep False None)` yields the same tree.
- In `(if input.keep :yes :no)`, the two singleton branches infer `enum({no,yes})`.
  That enum fits `text : str` without losing the narrower type on the conditional.
  The [tree checks](../conformance/elaboration.py) inspect both complete expressions, including branch types.
- Replacing absence with `1` tries `bool ⊔ int` and fails even if the guard is always true on test inputs.
  Replacing `input.keep` with `input.v` fails lookup because `v` belongs to `fallback`.
  Calling `(not state.a)` fails because `a` is an integer.
  Reading `state.a` in a helper fails because it has no state map.

Both frontends agree on these derivations.
Their acceptance boundaries differ in other cases.
The Fennel exporter accepts `(defn f [x int x int] x)` and `(defn and [x int] x)` as helper declarations.
The Hy checker rejects the duplicate parameter and the built-in name respectively.
Fennel resolves built-ins first, so the second declaration cannot override `and`.
Use unique parameter names and avoid built-in helper names for portable machines.
The [arithmetic profiles](#arithmetic-profiles) also differ in when an oversized decimal literal fails.

## Evaluation

The big-step judgment `P, ρ ⊢ e ⇓ r` relates a normalized, well-typed expression to one result.
The profile `P` supplies integer addition and subtraction.
The environment `ρ = (V, S, I, H)` contains the current parameter bindings, pre-state, selected input and helper definitions.
Its available values correspond to Γ above.
A result `r` is a value or the failure `evaluation`.
Values are integers, strict booleans, strings (including enum members), `absent` and `present(v)`.
Lua and Python erase the presence wrapper on scalars and use `nil` and `None` for absence.
The distinction is observable because payload types exclude absence.

Write `eval(e)` for the result in the current judgment.
For strict operands, evaluate from left to right, propagating the first failure without producing a value.
The rules below assume success of each demanded premise unless they explicitly give a failure.
Because operands are pure, an implementation may compute independent operands in another order if it preserves the result and failure class.
V1 does not distinguish two different arithmetic failures by location.

| Normalized node | Result rule |
| --- | --- |
| `lit(v)` | Return `v`. |
| `var(x)`, `state(f)`, `input(f)` | Read `V[x]`, `S[f]` or `I[f]`, treating a missing optional field as absent. |
| `none` | Return `absent`. |
| `some(e)` | Evaluate `e` to `v` and return `present(v)`. |
| `some?(e)` | Evaluate `e` and return true precisely for `present(v)`. |
| `default(e,d)` | Evaluate both `e` and `d` in order, then return the payload of `e` when present and the result of `d` otherwise. |
| `not(e)` | Evaluate `e` to a boolean and negate it. |
| `and(e₁,…,eₙ)` | Evaluate in order until false, returning false there and true if all succeed with true. |
| `or(e₁,…,eₙ)` | Evaluate in order until true, returning true there and false if all succeed with false. |
| `if(c₁,e₁,…,cₙ,eₙ,d)` | Test conditions in order, evaluating only the value of the first true condition or `d` if all are false. |
| `=(a,b)`, `not=(a,b)` | Evaluate both and return equality or its negation. |
| `<`, `<=`, `>`, `>=` | Evaluate both integers and use the indicated integer order. |
| `+`, `-` | Evaluate both integers and apply `P` to that operation and those values. |
| `call(h,e₁,…,eₙ)` | Evaluate every argument in the caller, bind the results positionally to the formals of `H[h]` and evaluate its body under `(bindings, ∅, ∅, H)` and the same profile. |

Only booleans enter the logical rules.
There is no implicit truth test on strings, numbers or options.
Strings compare by their encoded bytes in the shared representation.
Two absences are equal, two present values compare by payload, and presence differs from absence.
These rules apply after elaboration.
In particular, coercing an expression whose entire inferred type is `none` to an optional target replaces that expression with a typed absence node in both frontends.
A discarded subtree has no evaluation premise.

For initialization, evaluate requirements in order and stop with `requirement` at the first false one.
Then evaluate the initial assignments.
For each action of the input tag, use the same state and input environment.
A guard failure aborts the query that reached it.
`enabled` needs every guard of the selected tag, while `step` stops at the first true guard and reports `disabled` if it finds none.
All selected assignments read the old state and a failed assignment yields no successor.
An invariant is a separate state predicate.
See the [observation contract](preservation.md#contract) for the comparison of these results.

### Worked evaluations

In the [probe](../ir/fixtures/probe/machine.hy), bind `input.flag` to `present(false)`.
The lookup gives `present(false)`, so `some?` yields true.
For `(default input.flag True)` the two premises yield `present(false)` and true, and the result is false.
With `input.flag` absent, the same premises yield `absent` and true, so `some?` gives false and `default` gives true.
The two wire slots are `[false]` and `[]`.

Let `M = 2⁶³ − 1`, `state.a = M` and `state.ready = true` under checked arithmetic.
The addition `(+ state.a 1)` demands `M` and `1` and fails because `M + 1` is outside the profile.
The following contexts change which premises are required.

- `(if state.ready 0 (+ state.a 1))` evaluates the condition to true and the selected branch to zero.
  It never demands the failing addition.
  Likewise the first true operand decides `or`, and a first false operand decides `and`.
- With `input.v = present(0)`, `(default input.v (+ state.a 1))` first obtains the present zero and then demands the failing addition.
  The whole expression fails.
  Passing the addition to the helper `ignore` fails before entering its constant body.
- On `late` the first guard yields true and the second demands the addition.
  The enabled query fails, but the step returns action `earlier` and a fresh copy of the old state.

The [reference interpreter](../verification/reference/interpreter.fnl), [Lua emitter](../hosts/fennel/src/lemma-machines/fennel.fnl) and [Hy backend](../hosts/python/lemma/backend.py) implement these operations by different paths.
The [Lean expression proof](../proofs/Preservation.lean) covers only its own mathematical integer and boolean fragment.

## Arithmetic profiles

Let `L = −2⁶³` and `M = 2⁶³ − 1`.
For the mathematical result `z` of each addition or subtraction, the profile supplies the following result.
The checked profile is the meaning of a machine at run time.
Native Lua is a fast path that agrees with it when the arguments are well typed and every evaluated operation has `L ≤ z ≤ M`.

| Profile | Result at each operation | Where it applies |
| --- | --- | --- |
| Mathematical | `z` | Specification, Quint integers and the integer fragment in Lean |
| Checked signed 64-bit | `z` when `L ≤ z ≤ M`, otherwise `evaluation` | [Checked macro](machine-language.md#checked-execution), [portable Lua](../hosts/fennel/lua.fnl), [Python](../hosts/python/lemma/backend.py) and [JavaScript](../hosts/typescript/runtime.cjs) |
| Native Lua 5.4 with 64-bit integers | `L + ((z − L) mod 2⁶⁴)` | [Default macro](../hosts/fennel/src/lemma-machines/macros.fnl) and default interpreter on integer operands |

Model bounds restrict which parameters, states and inputs are considered.
They do not change an integer operator into a saturating operator.
The counter clamps because its second action stores the limit.
TLC also has implementation bounds on arithmetic, so check representability in the particular backend before comparing a run to mathematical evaluation.
The extreme values below are runtime and mathematical examples outside the tutorial model.

### Call boundary

The portable v1 codecs require integer literals in `[L,M]`.
On decimal `9223372036854775808` or `-9223372036854775809` the Fennel reader produces a non-integer number and elaboration fails.
Hy can read the larger integer and infer `int`, but writing v1 or constructing the checked backend fails.
The TypeScript reader accepts nonnegative `bigint` literals through `M` and uses signed `bigint` arguments.
It reads integer tokens without first rounding them to JavaScript `Number` values.

Use ordinary records, declared variants and the exact scalar types at every call.
Required fields must be present and optional absence may be represented by an omitted field.
Portable adapters reject unknown tags, extra fields, wrong scalar kinds, invalid enum members and out-of-range arguments as `malformed` before guard evaluation.
An overflow inside an expression on otherwise valid data is `evaluation`.
A false initializer requirement is `requirement` and a step without a matching action is `disabled`.
The model's relation omits disabled edges and rejected roots.
It makes no assertion about the diagnostic text or malformed host data.

The native Lua API trusts its caller.
An extra field is ignored, an unknown tag is disabled and a missing numeric operand can raise a Lua error.
A float can reach arithmetic and produce a float.
These behaviors lie outside the typed comparison.

### Boundary examples

| Case | Mathematical | Checked | Native Lua |
| --- | --- | --- | --- |
| `(M − 1) + 1` | M | M | M |
| `M + 1` | 2⁶³ | evaluation | L |
| `(M + 1) − 1` | M | evaluation at addition | M after two wraps |
| `(L − 1) + 1` | L | evaluation at subtraction | L after two wraps |
| `default(present(0), M + 1)` | 0 | evaluation | 0 |
| `if(true, 0, M + 1)` | 0 | 0 | 0 |
| Counter in counting mode at count L, limit 1, add 1 | add-below, count L + 1 | evaluation at `1 − L` | add-to-limit, count 1 |
| Add 1 with an extra field from count 0 at limit 3 | Outside the record domain | malformed | add-below, count 1 |

The [native and checked Lua tests](../hosts/fennel/tests/profiles_test.fnl) and [portable observations](../conformance/observations.py) distinguish wrapping, a skipped branch and eager overflow.
The counter state at count L is well typed but unreachable from a legal initialization.

### Sufficient conditions for agreement

Fix a common typed tree, equal argument values and strings with a common lossless encoding.
Require every literal, argument and intermediate demanded by either side to fit all compared profiles, including intermediates of helpers, requirements, defaults and guards examined only by `enabled`.
Assume valid host records and the same option encoding, variant order and action order.
Then the arithmetic rules give the mathematical result at each operation.
Induction on the evaluation rules gives equal branch decisions and values, using the acyclic helper order at calls.
This argument concerns the rules and assumes faithful implementations.

For transfer from a finite model, also require corresponding initial states, the same allowed input choices, closure within the explored domain, corresponding labeled steps and a predicate with the same meaning under the state projection.
For the [counter domain](../examples/counter/domain.fnl), counting states have `0 ≤ count < limit ≤ 3`.
The room is between one and three, and the only sum actually stored satisfies `count + by < limit`.
Reaching the exact boundary takes `add-to-limit` and performs no addition.
An application supplying larger limits, other strings or negative add amounts needs its own coverage argument even if every operation fits in 64 bits.
The [preservation evidence](preservation.md) separates this conditional argument from executed tests and mechanized proofs.

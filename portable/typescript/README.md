# A typed counter in TypeScript

Run the experiment from the repository root with Nix flakes and [uv with Python 3.15](../README.md).
Node and TypeScript are confined to the optional shell.

```sh
nix develop .#typescript -c make typescript
```

The [declaration](../machines/counter.ts) is the only TypeScript policy source.
The [compiler API reader](capture.cjs) checks it with [contextual types](machine.d.ts) and walks its syntax tree without importing or running the policy.
The [driver](../ts_counter.py) passes the result through the [portable checker](../lemma/schema.py), writes canonical [v1 data](../../docs/portable-ir.md) and reads it back.
The [JavaScript backend](runtime.cjs) builds executable closures from these data.
The [model bridge](../bridge.fnl) consumes the same export.

## Call the generated code

Enter the optional shell from the root.
The following commands create two files in a fresh temporary directory.

```sh
nix develop .#typescript
cd portable
work=$(mktemp -d)
uv run --locked python ts_counter.py export machines/counter.ts > "$work/counter.ir"
uv run --locked python ts_counter.py emit machines/counter.ts > "$work/counter.cjs"
node - "$work/counter.cjs" <<'JS'
const counter = require(process.argv[2]);
const first = counter.step(counter.initial(3n), { type: "add", by: 1n });
const input = { type: "add", by: 2n };
console.log(counter.enabled(first, input));
console.log(counter.stepWithAction(first, input));
JS
```

Only `add-to-limit` is enabled.
The successor has count `3n`, limit `3n`, mode `"stopped"` and note `"limit"`.
`step` returns a fresh state, while `stepWithAction` returns the pair of state and selected name.
The CommonJS module needs only Node at runtime.
The pinned shell uses Node 22 and TypeScript 5.9.
Both commands accept a trusted copy of the declaration for local edits.
The verification command always uses the checked-in counter and its matching domain.

## What is captured

| TypeScript declaration | Portable meaning |
| --- | --- |
| `type State` with named fields | Sorted state fields |
| `type Input` as a union of records with distinct literal `type` tags | Variants with their own fields |
| `bigint`, `boolean`, `string`, union of string literals | `int`, `bool`, `str`, enum |
| `note?: string` | Optional string, omitted or `undefined` for absence |
| Named single-return function | Pure helper with typed positional parameters |
| `init` arrow returning `requires` and `fields` | Ordered predicates and initial assignments |
| Ordered `actions` with a name, input tag, guard and update | First-match dispatch and simultaneous assignments |
| Named invariant arrows | State predicates emitted into the model |

The reader recognizes literal values, parameter references, direct state and input field reads, calls to earlier helpers, strict equality and inequality, comparisons, binary addition and subtraction, boolean negation and short-circuit operators.
A comparison with `undefined` on the right tests presence or absence.
For example, `state.note === undefined` lowers to `(not (some? state.note))`.
The reader checks expression syntax even in unreachable branches.
Unsupported forms fail with a source position.
The negative cases cover assignment, increment, external capture, an unsupported call, reading a field of another variant and a literal outside the signed range.

Use ordinary data records containing only declared fields.
Integers must be `bigint` values within the [signed 64-bit profile](../../docs/semantics.md#arithmetic-profiles).
JavaScript `Number` values are rejected even when integral.
Each addition and subtraction checks the result before any subsequent operation.
The JSON transport retains the original integer token when converting to `BigInt`.
Strings must be well-formed Unicode, so arbitrary byte strings in v1 are outside this experiment.
An absent optional assignment clears the field, while an omitted update preserves its old value.
Exceptions carry a `kind` of `malformed`, `requirement`, `disabled` or `evaluation`.
The [direct API tests](test.cjs) also cover bad records and arguments outside the wire range.

## Results and limits

- **Source capture.** The canonical counter exports from TypeScript, Fennel and Hy are identical after removing diagnostic locations.
  TypeScript and Hy share normalization, so this comparison does not independently validate every inferred type.
- **Execution.** The [16 handwritten observations](../observations.py) agree in JavaScript and for all three exports on portable Lua and Python.
  The [replay driver](replay.cjs) receives only the queries.
  A separate native search checks the Fennel implementation against the interpreter on the TypeScript export.
  Replaying the resulting three initializations and all 168 reachable queries agrees in JavaScript, portable Lua and Python.
  Of those queries, 117 are disabled.
- **Finite model.** The [tutorial domain](../../spec/machines/tutorial/domain.fnl) covers limits 1–3, counts 0–3, both modes, absent, manual and limit notes, add amounts 0–4, a stop with absent or manual reason, and reset.
  TLC reports no violation of domain closure, determinism or the three invariants in 21 reachable states.
  A separate run starts at all 33 domain states satisfying the checks and finds no preservation failure.
- **Controls.** Changing `<` to `<=` at the exact fill enables both adds.
  JavaScript selects `add-below` and TLC reports a violation of `Deterministic`.
  Replacing checked subtraction with a signed wrap changes the unreachable minimum-count probe from evaluation failure to `add-to-limit`.
  A crashed tool or a surviving mutant fails the command.

The counter warrants a second experiment with more complex optional data and conditional expressions.
It establishes feasibility for a narrow typed declaration.
The implementation does not accept general TypeScript or implement the full portable expression language.
It trusts the TypeScript compiler, syntax mapping, shared normalization and codec, JavaScript runtime, domain builder and model adapter.
The [preservation contract](../../docs/preservation.md) states the limits of transfer from finite results to executing code.

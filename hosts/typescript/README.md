# Typed policies in TypeScript

The [turn policy](../../examples/turn/machine.ts) is a typed declaration with six phases, three input variants, twelve ordered actions and seven invariants.
The [compiler API reader](capture.cjs) checks the declaration against [contextual types](machine.d.ts) and inspects its syntax without executing the source.
The [builder](ts_machine.py) uses the [portable checker](../python/lemma/schema.py) to normalize and validate [portable data](../../ir/README.md).
Both the [JavaScript runtime](runtime.cjs) and the [finite models](../../verification/correspondence/check.fnl) consume this export.

## Run the application

From the repository root with Nix flakes and [uv with Python 3.15](../python/README.md), run the self-contained example.

```sh
nix develop .#typescript -c make typescript-consumer
```

The [build script](consumer.sh) type-checks the [application](consumer.cts) against the generated `turn.d.cts`.
It also requires TypeScript to reject a reply missing `"steered?"`.
It copies only the two applications and their policies into a fresh directory and launches Node with an empty environment.
The example checks the states and action names after a refused tool call, settlement, steering and a terminal poll.
It tests a disabled terminal input and a malformed value received at runtime separately.
The optional shell supplies Node 22 and TypeScript 5.9.
The running application needs only Node.

To build your own copy, enter the optional shell from the root.

```sh
nix develop .#typescript
cd hosts/python
work=$(mktemp -d)
PYTHONPATH=.:../typescript:../../conformance uv run --locked python ../typescript/ts_machine.py build ../../examples/turn/machine.ts "$work"
cp ../typescript/consumer.cts "$work/"
(cd "$work" && tsc --strict --target es2022 --module node16 --lib es2022 consumer.cts && node consumer.cjs)
```

Import the CommonJS file from a TypeScript application alongside the generated declarations.

```ts
import { initial, enabled, stepWithAction, type Input } from "./turn.cjs";

const start = initial(2n, "none");
const reply: Input = { type: "reply", stop: "tool-use", "calls?": true, "steered?": false };
const names = enabled(start, reply);
const [refused, selected] = stepWithAction(start, reply);
```

The only enabled action is `"reply-refuse"`.
The returned state has phase `"refuse"`, one refusal and one request left.
`step` returns the fresh state alone.
When a policy declares outputs, `step` returns `[state, outputs]` and `stepWithAction` returns `[state, action, outputs]`, as the [second application](approval-consumer.cts) shows.
Use the returned state for the next call and serialize calls for each turn.
The application owns input validation at external boundaries, I/O, retries and side effects.
The model assumes no edits between calls.

For a local experiment, replace the source path with a trusted declaration.
A build names both output files after the source basename, so an unrelated `machine.ts` produces `machine.cjs` and `machine.d.cts`.
The bundled `counter`, `turn`, `clear` and `probe` declarations keep their example names in the output.
To inspect the export or use the original [counter](../../examples/counter/machine.ts), run these commands from `hosts/python/` in the same shell.

```sh
PYTHONPATH=.:../typescript:../../conformance uv run --locked python ../typescript/ts_machine.py export ../../examples/turn/machine.ts > "$work/turn.ir"
PYTHONPATH=.:../typescript:../../conformance uv run --locked python ../typescript/ts_machine.py emit ../../examples/counter/machine.ts > "$work/counter.cjs"
node - "$work/counter.cjs" <<'JS'
const counter = require(process.argv[2]);
const first = counter.step(counter.initial(3n), { type: "add", by: 1n });
console.log(counter.stepWithAction(first, { type: "add", by: 2n }));
JS
```

The second add selects `add-to-limit` and stops at count `3n` with note `"limit"`.
The original counter entry point is available from `hosts/python/` in the same shell.
Its `check` command runs the cross-host counter checks and TLC models.

```sh
PYTHONPATH=.:../typescript:../../conformance uv run --locked python ../typescript/ts_counter.py export > "$work/counter.ir"
PYTHONPATH=.:../typescript:../../conformance uv run --locked python ../typescript/ts_counter.py emit > "$work/counter.cjs"
PYTHONPATH=.:../typescript:../../conformance uv run --locked python ../typescript/ts_counter.py check
```

## What is captured

| TypeScript declaration | Portable meaning |
| --- | --- |
| `type State` with named fields | State fields sorted by name |
| `type Input` as a record or union with distinct literal `type` tags | Variants with their own fields |
| `bigint`, `boolean`, `string`, union of string literals | `int`, `bool`, `str`, enum |
| `flag?: boolean` | Optional boolean, including present false |
| Named single-return function | Pure helper with typed positional parameters |
| `init` arrow returning `requires` and `fields` | Ordered requirements and initial assignments |
| Ordered `actions` with names, input tags, guards and updates | First-match dispatch and simultaneous assignments |
| Named invariant arrows | State predicates for verification |

The forms below match the [language reference](../../docs/machine-language.md), and the [approval policy](../../examples/approval/policy.ts) uses most of them.

| TypeScript | Fennel |
| --- | --- |
| `const n = 4n;` before the machine | `(const n 4)` |
| `type Line = { seq: bigint; note?: bigint }` | `(record line {...})` |
| `FixedArray<typeof n, bigint>` | `(array n int)` |
| `Record<"read" \| "write", boolean>` | `(set-of :read :write)` |
| `Queue<Line>` and `[]` | `(queue line)` and `[]` |
| `const x = ...; return ...;` in a function body | `(let [x ...] ...)` |
| `at`, `put`, `push`, `remove`, `length`, `count`, `min`, `max` | the same names |
| `find(queue, x => ...)`, `first([1n, n], i => ..., fallback)` | `find`, `first` |
| `each([1n, n], i => ...)`, `every(...)`, `some(...)` | `for` as an array, in `and` and in `or` |
| `fill(value)` | one value given to a whole array |
| `repeat([1n, n], i => ...)` around rules or outputs | `for` around statements or `emit` |
| `type Output` and the third argument of `Machine` | `(output ...)` |
| `emit: [{ type: "run", call }]` | `(emit :run {: call})` |
| `condition ? { type: ... } : undefined` in `emit` | `when` |
| `{ input, decide: (state, input) => ... }` | `(on :kind true ...)` |
| `a ? rule : b ? rule : undefined` in `decide` | `choose` |
| a list of rules in `decide` | separate actions with their own guards |

### Checking blocks

A [checking block](../../docs/machine-language.md#checking-blocks) is a second constant after the machine.

```ts
const n = 2n;
type CheckState = { held: FixedArray<typeof n, boolean> };

const checking: Checking<State, Input, CheckState> = {
  init: (cap: bigint) => ({ requires: [cap <= n], fields: { held: fill(false) } }),
  assume: [{ input: "finish", holds: (state, input) => at(state.held, input.id, false) }],
  track: [{ input: "finish", update: (state, input) => ({ held: put(state.held, input.id, false) }) }],
  invariants: { "counts-held": state => state.open === count(state.held) },
};
```

Every constant, type and function between the machine and this one belongs to the block and is not shipped.
Put anything the machine itself uses above it.
Every property is optional.
`init` repeats the machine's leading parameters, since TypeScript needs their types.
`type CheckInput` and a fourth type argument add events, handled by rules in `actions`.
The compiler rejects a machine that reads `CheckState` and a block that updates `State`.
The [fixture](../../verification/fixtures/check-only/machine.ts) shows every part.

Names may be templates such as `` `place-${c}` ``.
Store a call's result in a `const` before reading one of its fields.
A `const` used twice is evaluated twice in JavaScript, while compiled Fennel evaluates it once.

Use exact string keys such as `"disabled?"` for fields and read them with `state["disabled?"]`.
Literal action, invariant and variant names also keep their spelling.
Only helper and parameter identifiers use dollar escapes.

| Identifier spelling | IR spelling |
| --- | --- |
| `tools$q` | `tools?` |
| `tool$hchoice` | `tool-choice` |
| `run$x` | `run!` |
| `price$$` | `price$` |

The reader rejects unknown escapes, duplicate fields and parameters, and collisions among helper, action and invariant names.
For example, an action called `"tools?"` would collide with `tools$q`.
Callback parameters are `state` and `input` in that order, with unused trailing parameters omitted.
Invariants see state alone.
A guard or update may read only fields of its own input variant.

Supported expressions include literals, parameter references, direct field reads, earlier helper calls, strict equality and inequality, ordered comparisons, addition, subtraction, multiplication by a constant, boolean negation, `&&`, `||` and conditional `p ? x : y`.
The reader checks both branches and the runtime evaluates only the selected one.
A comparison with `undefined` on the right tests presence or absence.
For example, `state.flag !== undefined` is true for present false.
`defaultValue(input.v, state.a + 1n)` evaluates both arguments even when `v` is present.
At the maximum signed integer the fallback overflows in the [probe](../../ir/fixtures/probe/machine.ts).
The reader rejects `??` because its lazy fallback would hide that error.
The [rejection cases](../../conformance/ts_conformance.py) require source positions for incompatible branches, an invalid variant read, mutation, external capture, unsupported calls, name collisions and out-of-range literals.

## Runtime contract

Use plain data records containing only declared fields, with no getters or proxies.
Trailing optional parameters can be omitted.
An omitted optional field or `undefined` means absence.
An explicit assignment to `undefined` clears an option, while an omitted update preserves its old value.
Pass well-formed Unicode strings and signed `bigint` values from −2⁶³ through 2⁶³−1.
The source reader accepts `bigint` literals with an optional minus sign through 2⁶³−1.
The runtime rejects `Number` arguments and checks each intermediate sum and difference.
Transport uses original JSON integer tokens to avoid rounding.
Exceptions have a `kind` of `malformed`, `requirement`, `disabled` or `evaluation`.
The [direct API tests](test.cjs) cover bad records, integer limits and arguments outside the wire range.

## Reproduce the evidence

From the repository root, choose a target with `nix develop .#typescript -c make`.

| Target | Scope |
| --- | --- |
| `typescript-check` | Solver-free capture, handwritten cases, runtime controls and exhaustive replay |
| `typescript-check CASE=probe` | All 18 boundary observations and their controls |
| `typescript-check CASE=turn` | Handwritten cases, all reachable queries and the independent steering rule |
| `typescript-consumer` | Isolated Node application and negative type check |
| `typescript-models` | Counter reachability, induction and an overlapping-guard mutant in TLC |
| `turn-correspondence` | Turn relation in Quint and TLC, model controls and the steering mutant |
| `typescript` | All cases, the consumer and both model targets |

The [shared cases](../../conformance/README.md#shared-cases) compare the three host exports after stripping only source locations.
Hy and TypeScript share normalization, so the suite also checks independent trees and observations.
The [Node replay driver](replay.cjs) receives field declarations and queries without expected answers.
It freezes the caller's records and compares `step` with `stepWithAction` even on rejected calls.
The [clear](../../ir/fixtures/clear/machine.ts) control reverses actions that produce identical successors.
Other controls expose an incorrect lazy default, sequential swap, arithmetic wraparound, overlap and a lost steering reset.

The [finite comparison](../../docs/preservation.md#what-carries-over-to-turn) covers 53 reachable turn states and 43 inputs per state.
Within those bounds the evidence supports the seven state invariants and deterministic dispatch for a caller following the contract.
The [steering rule](../../docs/steering-contract.md) checks a separate property of observed transitions.
These checks leave arbitrary TypeScript programs, other domains, application effects, host compilers and correctness of the model translations outside the guarantee.

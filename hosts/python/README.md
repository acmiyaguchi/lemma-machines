# Running the same machine in Hy and Fennel

Use uv for the Python side.
[pyproject.toml](pyproject.toml) requires Python 3.15 or newer, [.python-version](.python-version) selects 3.15 by default and [uv.lock](uv.lock) pins Hy 1.3.1.
The following commands were tested on CPython 3.15.3.
Use a recent uv with a stable 3.15 interpreter in its download catalog or supply an installed interpreter with `--python`.

## Python alone

From the repo root, enter the standalone project.
These commands need only uv and its Python dependencies.

```sh
cd hosts/python
PYTHONPATH=.:../../conformance uv run --locked python -m unittest -v
uv run --locked python -m lemma export ../../examples/counter/machine.hy > /tmp/counter.ir
uv run --locked python -m lemma emit /tmp/counter.ir
uv run --locked python -m lemma replay /tmp/counter.ir ../../ir/fixtures/traces/counter.trace
uv run --locked python -m lemma queens 8
uv run --locked python -m lemma queens 4 --export > /tmp/queens.ir
```

The CLI accepts one unexpanded Hy declaration for export.
See [counter.hy](../../examples/counter/machine.hy) for helpers and clearing an option with `None`, [turn.hy](../../examples/turn/machine.hy) for steering and [probe.hy](../../ir/fixtures/probe/machine.hy) for a simultaneous swap and an optional boolean.
For example, sending `{"type": "mark", "flag": False}` to the probe stores present false and sets ready to false.
Omitting flag clears it and sets ready to true.

In a Hy program run with `uv run --locked hy`, the macro returns an executable machine.

```hy
(require lemma.macros [defmachine])
(setv counter
  (defmachine tiny
    (state {:n int})
    (input :tick {})
    (init [] {:n 0})
    (action plus :tick True {:n (+ state.n 1)})))
(print (.step counter (.initial counter) {"type" "tick"}))
```

[The macro](lemma/macros.hy) checks raw forms before expansion.
[The frontend](lemma/frontend.py) and [type checker](lemma/schema.py) reject arbitrary calls, undeclared fields, invalid helper scopes and type errors.
[The codec](lemma/codec.py) restricts tokens before invoking Hy's reader, validates records and checks canonical bytes by reprinting.
It accepts only [lemma-ir and lemma-trace version 1](../../ir/README.md).
Use `lemma.codec.read("ir", text)` and pass the result to `lemma.backend.Machine`.
Only generated forms are compiled by Hy.
The emit command prints those forms for inspection, with the constant pool and runtime functions supplied by [the backend](lemma/backend.py).
Use `initial(*args)`, `enabled(state, input)`, `step(state, input)` and `step_with_action(state, input)` for execution.
The last returns a pair of successor and action name.

## Exporting Fennel from another project

With Fennel and Lua 5.4 available, use the absolute path to the checkout's exporter from any directory.

```sh
fennel /path/to/lemma-machines/scripts/machines/export.fnl "$PWD/machine.fnl" > machine.ir
```

Supply trusted source containing exactly one top-level defmachine declaration in the [supported language](../../docs/machine-language.md).
The exporter parses the file without executing surrounding forms or expanding user macros.
It writes one canonical v1 document to stdout without a trailing newline.
Errors go to stderr with a nonzero exit and no partial document.
Use the same source path for reproducible locations.
The matrix removes only location fields when comparing declarations from different files.

## Reproducing the checks

Run these from the repository root with uv on PATH.

```sh
nix develop -c make portable
nix develop -c make portable CASE=probe
nix develop -c make portable-models
nix develop -c make check-machines tlc
```

The first command runs unit tests and the full matrix.
Use CASE to select clear, counter, turn, probe or queens.
Both frontends feed both the Python backend and the Lua emitter through v1 data.
The Lua bridge also compares the independent interpreter on every replay.
The full run copies only the Python module and exported counter and turn artifacts into a separate directory and replays with an empty executable search path.
[Handwritten observations](../../conformance/observations.py) check ordered enabled names, first match, fresh snapshot updates and failures.
Negative controls change a guard, select the wrong branch with the same successor, and change a failure class.

The model targets supply separate evidence.
The first model target uses Hy counter data with the tutorial domain for Quint simulation, Apalache and TLC (21 reachable states and 33 distinct states in the induction run).
It also fetches the pinned upstream N=4 model and compares its TLC boards.
Set TLA_EXAMPLES to reuse a reference cache.
The last command runs the existing Fennel regression and verification suites.

Run `nix develop .#typescript -c make typescript-check` to include the optional [TypeScript frontend](../typescript/README.md) and JavaScript runtime.
This solver-free command uses the same v1 checker, trees and observations, followed by exhaustive counter and turn replay.
The separate `turn-correspondence` target checks the [finite turn models](../../docs/preservation.md#what-carries-over-to-turn).

### Shared cases

Run `nix develop -c make portable` for all paired cases or add `CASE=probe` to focus on evaluation order and types.
A case has a name, two trusted surface declarations, any expected typed nodes or rejections, and a handwritten [v1 trace](../../ir/README.md#trace-records).
The [runner](../../conformance/conformance.py) checks each Fennel export for stable bytes, reads each export back and compares canonical trees after removing only `at`.
Agreement between hosts alone cannot establish the intended semantics.

| Case | Fennel | Hy | Optional TypeScript | Independent checks |
| --- | --- | --- | --- | --- |
| clear | [clear.fnl](../../ir/fixtures/clear/machine.fnl) | [clear.hy](../../ir/fixtures/clear/machine.hy) | [clear.ts](../../ir/fixtures/clear/machine.ts) | Entire normalized tree, omission, clearing and priority with identical successors |
| probe | [probe.fnl](../../ir/fixtures/probe/machine.fnl) | [probe.hy](../../ir/fixtures/probe/machine.hy) | [probe.ts](../../ir/fixtures/probe/machine.ts) | Enum and option joins, simultaneous swap, present false, eager and lazy operands, overflow and later guard failure |
| counter | [machine.fnl](../../spec/machines/tutorial/machine.fnl) | [counter.hy](../../examples/counter/machine.hy) | [counter.ts](../../examples/counter/machine.ts) | Exact fill, overshoot, reset, malformed calls and integer limits |
| turn | [machine.fnl](../../spec/machines/turn/machine.fnl) | [turn.hy](../../examples/turn/machine.hy) | [turn.ts](../../examples/turn/machine.ts) | Steering after a refusal, aborted calls, provider errors, cap and tool dispatch |

The [elaboration cases](../../conformance/elaboration.py) give expected records directly, without calling either checker to construct them.
For example, the two branches of `(if input.keep :yes :no)` infer a sorted enum even though the destination field accepts any string.
Each rejection row gives a class, one source substitution per host and the diagnostic fragments that identify that class.
The Fennel exporter must also exit unsuccessfully without writing partial output.
Controls change a literal's inferred type and reverse two actions with the same update.

The [observations](../../conformance/observations.py) use independent queries, so a pre-state need not be reachable.
In `clear`, the event below starts with a present false flag and ends with it absent.
The selected name distinguishes this result from choosing the second action.

```python
dict(pre=[7, [False]], input="clear", args=[],
     enabled=["preferred", "fallback"], action="preferred", post=[7, []])
```

An initializer uses `init` in place of `pre`, `input` and `args`.
A failed operation supplies `failure` in place of the successor and selected name.
Omit `enabled` when the separate query fails, even if the step succeeds.
The [portable tests](test_portable.py) deliberately substitute the wrong selected name without changing the returned state.
These sampled expectations are separate from [exhaustive finite validation](../../docs/preservation.md).

### N-Queens

[The Hy generator](lemma/queens.hy) uses a row count and N column slots in 0 through N.
Zero marks an empty slot and each input places one queen in a column from 1 through N.
State identity includes the row count and every slot.
The matrix compares exact sorted sets, checks occupied columns and diagonals independently in Python and replays five observations from a missing diagonal constraint.
The two N=4 solutions are 2413 and 3142.

| N | Prefixes including empty | Boards | Fennel → Lua | Fennel → Python | Hy → Lua | Hy → Python |
|---|---:|---:|---:|---:|---:|---:|
| 4 | 17 | 2 | 0.541 s | 0.257 s | 0.490 s | 0.177 s |
| 8 | 2,057 | 92 | 0.954 s | 1.162 s | 0.893 s | 1.137 s |

These are wall times from one local run after frontend export.
Lua includes bridge process startup and Python runs in process.
The finite comparisons give no guarantee for other sizes or all machines.

## Portability findings

The first host difference is truthiness.
Lua treats zero and the empty string as true while Python treats both as false.
Python also equates True with 1 and Lua distinguishes them.
Letting either behavior leak through a strict boolean boundary is a backend bug.
The portable adapters check types before execution, evaluate default arguments eagerly and keep conditional branches lazy.
Absent options use empty slots and present false uses a singleton containing false.
A step uses the first match even if a later guard fails during the separate enabled query.

The integer width was a backend choice left open by v1.
Both adapters enforce signed 64-bit integers from −2⁶³ through 2⁶³−1, including intermediate additions and subtractions.
Out-of-range arguments are malformed and arithmetic overflow is an evaluation failure.
A failed initialization requirement and a disabled input have separate failure classes.
These checks are opt-in for Lua through [the portable adapter](../fennel/lua.fnl).
The original Fennel macro retains its caller assumptions and native Lua arithmetic.

Proceed with Hy for this bounded language.
Canonical declarations match and the shared observations catch dispatch errors that comparing final states alone would miss.
The ongoing cost is maintaining a second type checker, host syntax mapping, generated code and boundary checks each time the language changes.
A Scheme port would need a data-only reader, byte-preserving strings, hygienic generated bindings, a separate absence representation from both #f and the empty list, strict boolean checks and the same range checks on exact integers.

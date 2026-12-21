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

## Cross-host checks

From the repository root run `nix develop -c make portable` with uv installed.
See the [shared cases](../../conformance/README.md#shared-cases) for the independent expectations and the [Fennel exporter](../fennel/README.md#exporting-fennel-from-another-project) for the other frontend.

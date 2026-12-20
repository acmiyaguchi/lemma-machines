# Lemma Machines

Write a sequential state machine in Fennel, run it as ordinary compiled code and check a finite model of its decisions in Quint.
The same checked intermediate representation (IR) also runs through a small reference interpreter.

This is an experimental library.
The Fennel compiler produces Lua and the generated step has no solver dependency.
The interpreter, fixtures and model checker are development tools.

## Try it

From the repository root with Nix flakes enabled, run the [capped counter](spec/machines/tutorial/machine.fnl).

```sh
nix develop -c make demo
```

Adding five to a counter capped at three prints `stopped  3  limit`.
The [demo](scripts/demo.fnl) sets the Fennel source and macro search paths and asserts that the original state is unchanged.

```fennel
(import-macros {: defmachine} :lemma-machines.macros)

(defmachine counter
  (state {:n int :limit int})
  (input :tick {})
  (init [limit int] (requires (> limit 0)) {:n 0 :limit limit})
  (action increment :tick (< state.n state.limit) {:n (+ state.n 1)})
  (invariant bounded (and (>= state.n 0) (<= state.n state.limit))))
```

The macro returns a module with `initial`, `enabled` and `step`.
The last tick at the limit is disabled.
The compiled step raises if no action accepts the input and takes the first match if several guards hold.
The generated determinism check flags overlapping guards.

## Check the evidence

| Command | Scope |
| --- | --- |
| `nix develop -c make check` | Busted tests, handwritten expectations, compiled versus interpreted behavior and negative controls |
| `nix develop -c make models` | Generate temporary Quint models, simulate, run Apalache checks and exercise source mutations |
| `nix develop -c make check-machines` | Both suites |

Read the [language reference](docs/machine-language.md) to write a machine and the [theory note](docs/machine-theory.md) to understand what the checks establish.
A proof about a generated model depends on the stated domain and does not verify the compiler.
Both execution paths can agree on an incorrect policy.
The [steering fixtures](spec/machines/fixtures/cases/steering.fnl) demonstrate why independent expectations matter.

## Origin and scope

Seeded from [fen at f178cbff](https://github.com/acmiyaguchi/fen/tree/f178cbff62e47bb05a7081be3b78a2abf03700eb) under the [MIT license](LICENSE).
The snapshot includes the Fennel library, reference interpreter, fixtures, verification scripts and pinned Nix tools.
The turn example preserves the original policy as a regression workload.
Application-specific conformance against fen's production agent, its handwritten Quint policy and hot reload remain in fen.
No fen checkout is required.

Current limitations include zero-parameter initializers and single-field states in the Quint adapter, and differences between Lua integer overflow and mathematical integers.
Use trusted machine sources and domain files.
See the [issue tracker](https://github.com/acmiyaguchi/lemma-machines/issues) for the research plan.

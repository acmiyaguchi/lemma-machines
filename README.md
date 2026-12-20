# Lemma Machines

Write a sequential state machine in Fennel, run it as ordinary compiled code and check a finite model of its decisions in Quint.
The same checked intermediate representation (IR) also runs through a small reference interpreter.

This is an experimental library.
The Fennel compiler produces Lua and the generated step has no solver dependency.
The interpreter, fixtures and model checker are development tools.

## Why

Policy code such as an agent's turn loop is a small state machine buried in host code.
Testing the code shows what it did on the cases someone thought of.
A separate model shows what a design allows, but nothing ties the model to the code that ships.

Lemma Machines lets you describe the rule once and ask it different questions.
The compiled Lua answers what happens to this state and input.
The model checker answers whether any reachable state within a finite domain breaks an invariant or enables two actions at once.
The reference interpreter and handwritten fixtures check that the compiled code means what the source says.

The project studies how far that idea goes and what each piece of evidence actually establishes.
The [theory note](docs/machine-theory.md) states the semantics and sketches further interpretations, such as TLA+ and Alloy.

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

## Use it from another project

`make install PREFIX=<dir>` copies the macros and their compile-time dependencies to `<dir>/share/lua/5.4/lemma-machines/`.
Compile a machine with `fennel --add-macro-path "<dir>/share/lua/5.4/?.fnl" --compile machine.fnl > machine.lua`; the output runs under plain Lua 5.4.
Generated Lua does not track library changes, so make the installed sources prerequisites of each generated file.
The [language reference](docs/machine-language.md#using-the-library-outside-this-repository) describes the layout and the rebuild rule.
Packaging is private: there is no published rock.

## Check the evidence

| Command | Scope |
| --- | --- |
| `nix develop -c make check` | Busted tests, handwritten expectations, compiled versus interpreted behavior, negative controls and the external consumer test |
| `nix develop -c make models` | Generate temporary Quint models, simulate, run Apalache checks, check the models against the handwritten fixtures and exercise source mutations |
| `nix develop -c make check-machines` | Both suites |

Read the [language reference](docs/machine-language.md) to write a machine and the [theory note](docs/machine-theory.md) to understand what the checks establish.
A proof about a generated model depends on the stated domain and does not verify the compiler.
Both execution paths can agree on an incorrect policy.
The [steering fixtures](spec/machines/fixtures/cases/steering.fnl) demonstrate why independent expectations matter.
The [steering contract](docs/steering-contract.md) shows that one short transition rule can catch the same defect.

## How it fits together

```text
machine.fnl ──defmachine──▶ ir.fnl (elaborate and check) ──▶ normalized IR
                                                             │
        ┌────────────────────────────────────────────────────┼─────────────────────────┐
        ▼                                                    ▼                         ▼
  fennel.fnl → Lua 5.4                          interpreter.fnl (spec only)    quint.fnl + domain.fnl
  initial / enabled / step                      differential replay            simulation, Apalache proofs
```

| Path | Contents |
| --- | --- |
| [`src/lemma-machines/`](src/lemma-machines) | The library: elaborator, Fennel emitter, macros and Quint adapter |
| [`spec/machines/`](spec/machines) | Reference interpreter, differential replay, fixture corpus and the tutorial and turn machines |
| [`scripts/`](scripts) | Fixture runner, model generation and solver drivers |
| [`tests/`](tests) | Elaborator unit tests |
| [`docs/`](docs) | Language reference and theory note |

Contributors and coding agents should read [AGENTS.md](AGENTS.md).

## Direction

The open [issues](https://github.com/acmiyaguchi/lemma-machines/issues) form a rough sequence.

1. Make the current evidence trustworthy: fix the Quint shapes ([#1](https://github.com/acmiyaguchi/lemma-machines/issues/1)), compare enabled actions and failure classes during replay ([#2](https://github.com/acmiyaguchi/lemma-machines/issues/2)) and test an independent property against the steering defect ([#4](https://github.com/acmiyaguchi/lemma-machines/issues/4)).
2. Decide the model checker: prototype a TLA+ backend checked exhaustively with TLC ([#8](https://github.com/acmiyaguchi/lemma-machines/issues/8)).
3. Specify a portable IR and trace format ([#3](https://github.com/acmiyaguchi/lemma-machines/issues/3)).
4. Build on it: native exploration with shortest witnesses ([#5](https://github.com/acmiyaguchi/lemma-machines/issues/5)) and a Hy frontend experiment ([#6](https://github.com/acmiyaguchi/lemma-machines/issues/6)).

## Origin and scope

Seeded from [fen at f178cbff](https://github.com/acmiyaguchi/fen/tree/f178cbff62e47bb05a7081be3b78a2abf03700eb) under the [MIT license](LICENSE).
The snapshot includes the Fennel library, reference interpreter, fixtures, verification scripts and pinned Nix tools.
The turn example preserves the original policy as a regression workload.
Application-specific conformance against fen's production agent, its handwritten Quint policy and hot reload remain in fen.
No fen checkout is required.

Current limitations include differences between Lua integer overflow and mathematical integers, and the closed set of types and operations listed under [Unsupported](docs/machine-language.md#unsupported).
Use trusted machine sources and domain files.
See the [issue tracker](https://github.com/acmiyaguchi/lemma-machines/issues) for the research plan.

The [portable IR and trace proposal](docs/portable-ir.md) includes a Fennel reader and writer for trusted v1 data. Run `nix develop -c make check` for round-trip and replay tests.

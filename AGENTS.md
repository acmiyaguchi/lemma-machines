# Agent guide

Lemma Machines is an experimental library for sequential state machines written once in Fennel and interpreted several ways.
A machine compiles to ordinary Lua for production, runs through an independent reference interpreter for differential testing, and generates a finite model for checking.
Read the [README](README.md) for the purpose, the [language reference](docs/machine-language.md) for shipped behavior and the [theory note](docs/machine-theory.md) for what each check establishes.
Keep the README focused on purpose and shipped behavior.
Put priorities in the [roadmap](docs/roadmap.md), dated decisions and findings in the [research journal](docs/research-journal.md), and actionable tasks in the [issue tracker](https://github.com/acmiyaguchi/lemma-machines/issues).

## Setup and commands

Every tool comes from the Nix dev shell: Lua 5.4, Fennel, Busted, Quint and Apalache.
Run commands from the repository root.

| Command | What it runs | Cost |
| --- | --- | --- |
| `nix develop -c make check` | Busted tests (`tests/`, `spec/machines/**/*_test.fnl`), the fixture corpus with its negative controls and differential replay, and the external consumer test (`make check-package`) | Fast, no solver |
| `nix develop -c make models` | Generates temporary Quint models, simulates them, runs Apalache proofs, checks them against the fixture cases and checks source mutants | Slow, needs JVMs |
| `nix develop -c make check-machines` | Both of the above | Slow |
| `nix develop -c make demo` | The capped-counter demo | Fast |

`MACHINES=spec/machines/tutorial` restricts `make models` to one machine.
`MACHINES_VERIFY=0` skips the Apalache proofs.
Generated models are temporary and never checked in.

## Layout

| Path | Role |
| --- | --- |
| `src/lemma-machines/ir.fnl` | Elaborator: validates unexpanded syntax against a closed set of forms and produces the normalized IR. The semantic core. |
| `src/lemma-machines/fennel.fnl` | Emits Fennel forms for `initial`, `enabled` and `step` from the IR. |
| `src/lemma-machines/macros.fnl` | `defmachine` and `machine-ir` macros. |
| `src/lemma-machines/quint.fnl` | Verification adapter: IR plus a domain table to a Quint model. |
| `spec/machines/interpreter.fnl` | Reference interpreter over the IR. Development only. |
| `spec/machines/differential.fnl` | Replays the interpreter against the compiled backend. |
| `spec/machines/fixtures/` | Handwritten expectations, negative controls and fixture machines. |
| `spec/machines/{tutorial,turn}/` | Example machines with `domain.fnl` check bounds and `mutants.tsv` source mutations. |
| `spec/machines/turn/contract.fnl` | Independent steering contract over observed pre/input/post transitions ([note](docs/steering-contract.md)). |
| `spec/machines/{shape-control,nullary-init,single-field,nullary-single}/` | Regression machines for Quint shapes: a zero-parameter `init` and a single state field. |
| `scripts/machines/` | Fixture runner, model generator and the `make models` driver. |
| `scripts/spec/` | Quint simulation and Apalache proof runners. |
| `scripts/package/` | External consumer test for the `make install` layout. |
| `tests/` | Unit tests for the elaborator and the Quint adapter. |

## Rules

- Keep the IR the single source of meaning. Emitters and adapters derive everything from the IR and a domain table. Machine sources never contain backend syntax.
- Keep the reference interpreter independent. It must never call the Fennel emitter, compile a generated expression or run a model checker. Production code never requires it.
- Never weaken an independent check to make a change pass. The handwritten fixtures, negative controls and mutants exist because the compiled code and the interpreter share the elaborator and can agree on a wrong policy. A control that stops failing is a bug.
- Generated steps must not mutate caller-owned state, input or initialization arguments.
- `docs/machine-language.md` describes shipped behavior only, with the code as ground truth. Update it, and the README's limitations, in the same change as the behavior. Put proposals in `docs/machine-theory.md` or an issue.
- Report finite-domain model results, Lua behavior and proofs separately. A model proof covers the stated domain and does not verify the compiler.
- Do not change the upstream `fen` repository or publish packages unless an issue explicitly asks.
- Treat machine sources and domain files as trusted input. Do not load untrusted ones.

## Style

- Fennel: follow the surrounding code. Modules return a table `M`, files start with a comment stating purpose and scope, and errors carry the offending name.
- Markdown: one sentence per line, plain wording, links to code as ground truth.
- Commit messages: imperative summary line, body explaining why.

## Done means

- `nix develop -c make check` passes.
- If the change touches an emitter, the IR, a domain or the model adapter, `nix develop -c make check-machines` also passes, or the reason it cannot run is stated.
- New behavior has a handwritten fixture or test with an independent expectation, and a negative control where a check could pass vacuously.
- Documentation matches the shipped behavior.

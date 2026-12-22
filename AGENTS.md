# Agent guide

Lemma Machines is an experimental library for sequential state machines written once in Fennel and interpreted several ways.
A machine compiles to ordinary Lua for production, runs through an independent reference interpreter for differential testing, and generates a finite model for checking.
Read the [README](README.md) for the purpose, the [language reference](docs/machine-language.md) for shipped behavior and the [theory note](docs/machine-theory.md) for what each check establishes.
Keep the README focused on purpose and shipped behavior.
Put priorities in the [roadmap](docs/roadmap.md), dated decisions and findings in the [research journal](docs/research-journal.md), and actionable tasks in the [issue tracker](https://github.com/acmiyaguchi/lemma-machines/issues).

## Setup and commands

The Nix shell provides Lua 5.4, Fennel, Busted, Quint, TLC and Apalache.
Install uv separately for cross-host checks.
Run commands from the repository root.

| Command | What it runs | Cost |
| --- | --- | --- |
| `nix develop -c make check` | Busted tests, fixtures, differential replay, negative controls, external consumers and five offline examples | Fast, no solver |
| `nix develop -c make models` | Generates temporary Quint models, simulates them, runs Apalache proofs, checks them against the fixture cases and checks source mutants | Slow, needs JVMs |
| `nix develop -c make check-machines` | Both of the above | Slow |
| `nix develop -c make demo` | The capped-counter demo | Fast |
| `nix develop -c make portable` | Locked Python tests and Fennel/Hy replay across Lua and Python | No solver |
| `nix develop -c make portable-models` | Hy exports against Quint, Apalache and TLC | Slow |
| `nix develop .#typescript -c make typescript` | Cross-host checks, standalone consumer and model comparisons | Slow |

`MACHINES=examples/counter` restricts `make models` to one machine.
`MACHINES_VERIFY=0` skips the Apalache proofs.
Generated models are temporary and never checked in.

## Layout

| Path | Role |
| --- | --- |
| `hosts/fennel/src/lemma-machines/` | Source elaborator (`ir.fnl`), Lua emission, macros and wire codec. |
| `hosts/fennel/package/` | Compiler installation, build rule and external consumer. |
| `hosts/python/` | Locked Hy frontend, Python validators, runtime and CLI. |
| `hosts/typescript/` | Declaration capture, typed builds and standalone JavaScript execution. |
| `ir/` | Version 1 [machine and trace contract](ir/README.md) and representation fixtures. |
| `conformance/` | Case registry, handwritten expectations and cross-host comparisons. |
| `verification/reference/` | Independent interpreter over the elaborated IR. |
| `verification/replay/`, `verification/exploration/` | Differential execution and graph search. |
| `verification/domains/`, `verification/quint/`, `verification/tla/` | Finite domain builder and model adapters. |
| `verification/fixtures/` | Handwritten cases, controls and four shape regressions. |
| `verification/machines/`, `verification/correspondence/`, `verification/package/` | Drivers, relation checks and optional verifier packaging. |
| `examples/` | Worked problems including the counter, turn [steering contract](docs/steering-contract.md), [batch refinement](examples/batch/README.md), [mailbox queues](examples/mailbox/README.md) and Chord. |
| `proofs/` | Separate mechanized proofs. |

Follow the [contributor exercises](docs/contributing.md) to add a host, checker or example.
Use the [compatibility baseline](docs/m8-baseline.md) to check suite discovery after moves.

## Rules

- Keep the IR the single source of meaning. Emitters and adapters derive everything from the IR and a domain table. Machine sources never contain backend syntax.
- Keep the reference interpreter independent. It must never call the Fennel emitter, compile a generated expression or run a model checker. Production code never requires it.
- Never weaken an independent check to make a change pass. The handwritten fixtures, negative controls and mutants exist because the compiled code and the interpreter share the elaborator and can agree on a wrong policy. A control that stops failing is a bug.
- Generated steps must not mutate caller-owned state, input or initialization arguments.
- `docs/machine-language.md` describes shipped behavior only, with the code as ground truth. Update it, and the [limits](docs/evidence.md#limits-of-the-evidence), in the same change as the behavior. Put proposals in `docs/machine-theory.md` or an issue.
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

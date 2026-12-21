# Lemma Machines

Lemma Machines explores how programmers can write executable policies in their host language and formally verify properties of those policies from the same source.

Write a sequential state machine with `defmachine` in [Fennel](hosts/fennel/README.md) or [Hy](hosts/python/README.md).
The macros accept a restricted set of expressions so the library can derive executable code and verification models from a shared intermediate representation (IR).
An optional [TypeScript frontend](hosts/typescript/README.md) reads typed declarations into the same IR and builds a standalone JavaScript module with matching types.
The IR also drives the reference interpreter, [native exploration](docs/exploration.md) and [TLA+ generation for TLC](docs/tlc.md).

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

A proof about a finite model covers the stated domain.
The [preservation checks](docs/preservation.md) compare model decisions with executable behavior under explicit assumptions.
The [theory note](docs/machine-theory.md) explains what each check establishes.

## Try it

From the repository root with Nix flakes enabled, run the [capped counter](examples/counter/machine.fnl).

```sh
nix develop -c make demo
```

Adding five to a counter capped at three prints `stopped  3  limit`.
The [demo](examples/counter/demo.fnl) sets the Fennel source and macro search paths and asserts that the original state is unchanged.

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

Run `make install PREFIX="$HOME/.local"` from this checkout.
Add the installed [GNU Make rule](hosts/fennel/package/build.mk.in) to a consumer's Makefile.

```make
include $(HOME)/.local/share/lua/5.4/lemma-machines/build.mk
$(eval $(call lemma_machine,machine.lua,machine.fnl))
```

Run `make machine.lua` in the consumer project.
The rule tracks changes to the machine and compiler, and a failed build leaves the previous module usable under plain Lua 5.4.
See the [language reference](docs/machine-language.md#using-the-library-outside-this-repository) for custom prefixes and rebuilds.

To check models from an external project, run `make install-verifier PREFIX="$HOME/.local"` from this checkout.
From the project, run `"$HOME/.local/bin/lemma-verify" machine.fnl domain.fnl` with Fennel, Quint, Apalache and Bash on the executable search path.
The [verifier](docs/machine-language.md#checking-an-external-project) reports simulation, bounded safety and induction separately.

## Check the evidence

| Command | Scope |
| --- | --- |
| `nix develop -c make check` | Busted tests, handwritten expectations, compiled versus interpreted behavior, negative controls, the external consumer tests and five offline examples |
| `nix develop -c make models` | Generate temporary Quint models, simulate, run Apalache checks, check the models against the handwritten fixtures and exercise source mutations |
| `nix develop -c make check-machines` | Both suites and the external project's full verifier checks |

Use `nix develop -c make explore` for native breadth-first search and `nix develop -c make tlc` for TLC reachability, induction and mutant replay.
Run `nix develop -c make counts` to compare the native state counts with a fixed point computed in Quint.

Use `VALIDATE=1 nix develop -c make explore` to compare every reachable query with compiled Lua.
Run `nix develop -c make correspondence` for the counter's Quint and TLC relations and `make proofs` for the separate Lean experiments.
The [preservation contract](docs/preservation.md) explains coverage, mutation controls and the gap between the stack compiler theorem and production code.

Read the [language reference](docs/machine-language.md) to write a machine and the [theory note](docs/machine-theory.md) to understand what the checks establish.
A proof about a generated model depends on the stated domain and does not verify the compiler.
Both execution paths can agree on an incorrect policy.
The [steering fixtures](verification/fixtures/cases/steering.fnl) demonstrate why independent expectations matter.
The [steering contract](docs/steering-contract.md) shows that one short transition rule can catch the same defect.

## How it fits together

```text
machine.fnl → defmachine → ir.fnl → checked IR
                                    ├─ fennel.fnl → Lua 5.4
                                    ├─ interpreter.fnl → replay and native search
                                    ├─ quint.fnl → simulation and Apalache
                                    ├─ tla.fnl → TLC
                                    └─ wire.fnl → versioned s-expressions
```

| Path | Contents |
| --- | --- |
| [Hosts](hosts/) | Fennel and Lua, Hy and Python, TypeScript and JavaScript |
| [IR](ir/README.md) | Machine and trace formats, with canonical fixtures |
| [Conformance](conformance/README.md) | Shared observations and comparisons across hosts |
| [Verification](verification/) | Independent interpretation, replay, exploration and model checks |
| [Examples](examples/README.md) | Worked problems, domains, traces and contracts |
| [Proofs](proofs/) | Mechanized results with their own assumptions |
| [Documentation](docs/) | Language, theory and research notes |

See the [worked contributor guide](docs/contributing.md) to add a host, checker or example.
Contributors and coding agents should read [AGENTS.md](AGENTS.md).

## Examples and verification milestones

[M0](https://github.com/acmiyaguchi/lemma-machines/milestone/6) brings together replay, the [portable IR and trace format](ir/README.md), native search and the two model checkers.
The [five runnable examples](examples/README.md) check the following results.

| Example | Local result | Pinned reference comparison |
|---|---|---|
| [M1 · N-Queens](examples/queens.fnl) | 92 distinct eight-queen solutions | Exact solutions at N=4 |
| [M2 · Two-phase commit](examples/commit.fnl) | 56 states and a stalled coordinator witness | All 12 participant pairs |
| [M3 · Klotski](examples/klotski.fnl) | Shortest path of 116 one-cell moves | Legal successor sets at four positions |
| [M4 · Single-decree Paxos](examples/paxos.fnl) | Agreement in 3,921 states | All 169 vote and choice projections |
| [Chord ring maintenance](examples/chord/README.md) | A split in the original protocol and one ordered ring throughout 20,428 corrected states across two bounds | Three original Alloy traces and all 27 scheduled corrected transitions |

Run `nix develop -c make examples` locally.
Use `nix develop -c make examples-tlc` for the first four references and `nix develop .#alloy -c make chord-alloy` for Chord.
Each example replays a counterexample through the compiled machine and independent interpreter.
The Chord searches cover the stated initial topologies and bounds.
The scheduled recovery demonstrates one execution after churn stops and leaves general liveness open.

## M5 · Cross-language machine semantics

The [Hy project](hosts/python/README.md) uses uv and Python 3.15 or newer.
Run `nix develop -c make portable` with uv installed to replay counter, steering and boundary cases and compare exact N-Queens solutions across both frontends and both runtimes.
Run `nix develop -c make portable-models` for the Hy counter model checks and pinned N=4 TLC comparison.
The [standalone commands](hosts/python/README.md#python-alone) run without Lua, Fennel or a solver.

## M6 · Semantic preservation and verified compilation

The [elaboration](docs/elaboration.md) and [expression rules](docs/semantics.md) describe what Fennel and Hy share and where their checks differ.
The optional [TypeScript counter](hosts/typescript/README.md) produces a standalone JavaScript module and the same portable IR as the Fennel and Hy counters.
With uv installed, run `nix develop .#typescript -c make typescript-check CASE=counter` for the 16 handwritten cases and all 168 reachable counter queries.
Run `nix develop .#typescript -c make typescript-models` for the counter's TLC checks.
The [preservation contract](docs/preservation.md) separates the finite results from the Lean proofs.

## M7 · TypeScript conformance and policy verification

The [turn declaration](examples/turn/machine.ts) supplies both the policy called by a [typed Node application](hosts/typescript/consumer.cts) and the models for Quint and TLC.
Run `nix develop .#typescript -c make typescript-check` for solver-free replay of clear, probe, counter and turn.
Lua, Python and JavaScript agree on all 2,279 turn queries in the [finite domain](docs/preservation.md#what-carries-over-to-turn).
Run `nix develop .#typescript -c make turn-correspondence` to compare the turn models with the native relation.
Use `nix develop .#typescript -c make typescript` to include the [isolated consumer](hosts/typescript/README.md#run-the-application) and both model checks.

## Origin and scope

Seeded from [fen at f178cbff](https://github.com/acmiyaguchi/fen/tree/f178cbff62e47bb05a7081be3b78a2abf03700eb) under the [MIT license](LICENSE).
The snapshot includes the Fennel library, reference interpreter, fixtures, verification scripts and pinned Nix tools.
The turn example preserves the original policy as a regression workload.
Application-specific conformance against fen's production agent, its handwritten Quint policy and hot reload remain in fen.
No fen checkout is required.

The adapters assume trusted finite domains and arithmetic within backend limits.
The default Lua backend wraps integer overflow while the portable adapters check signed 64-bit arithmetic.
The experimental TypeScript reader accepts a [restricted declaration syntax](hosts/typescript/README.md#what-is-captured) with `bigint` arguments and well-formed Unicode strings.
See [Unsupported](docs/machine-language.md#unsupported) for language limits and [TLC measurements](docs/tlc.md#measurements) for explicit search limits.
Use trusted machine sources and domain files.

See also the [roadmap](docs/roadmap.md) and [research journal](docs/research-journal.md).

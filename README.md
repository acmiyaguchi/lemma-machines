# Lemma Machines

Lemma Machines is an experimental library for writing executable policies as sequential state machines and checking their behavior from the same declarations.
Write a machine in [Fennel](hosts/fennel/README.md), [Hy](hosts/python/README.md) or [TypeScript](hosts/typescript/README.md).
All three accept the same language.
The Hy and TypeScript hosts are still experimental, and the [changelog](CHANGELOG.md) says what stays compatible.
Run the resulting policy in Lua, Python or JavaScript without a solver.

A policy can pass every state invariant and still make the wrong decision.
In the [turn policy](examples/turn/README.md), a steered reply should clear earlier refusals.
A deliberately faulty version retains them, yet all its states still satisfy the generated invariants.
An [independent rule](docs/steering-contract.md) comparing the state before and after the reply catches the defect.

## Try it

With Nix flakes enabled, run the [capped counter](examples/counter/README.md) from the repository root.

```sh
nix develop -c make demo
```

The [demo](examples/counter/demo.fnl) loads the [Fennel declaration](examples/counter/machine.fnl) and makes these calls.

```fennel
(local start (counter.initial 3))
(local next-state (counter.step start {:type :add :by 5}))
(print next-state.mode next-state.count next-state.note)
```

It prints `stopped  3  limit`.
The original state still has count zero.
The demo exercises an add of five in Lua, while the [finite domain](examples/counter/domain.fnl) checks adds from zero through four.

```sh
VALIDATE=1 nix develop -c make explore
```

This explores the counter from limits one through three and compares the interpreter with compiled Lua.
It finds 21 reachable states and checks eight inputs at each state.
Of those 168 queries, 51 produce transitions and 117 are disabled.
[Follow one exact-limit add](docs/machine-theory.md#worked-example-an-exact-limit-add) through the runtime and both model encodings.

## How it fits together

The three frontends accept restricted declarations and produce the same kind of typed intermediate representation (IR).
Each host has its own execution path.
The [v1 interchange format](ir/README.md) also lets development tools compare declarations and replay observations across hosts.

```text
Fennel ─────┐                       ┌─ Fennel emitter → Lua
Hy ─────────┼─→ typed machine IR ───┼─ Hy backend → Python
TypeScript ─┘           │           └─ TypeScript builder → JavaScript
                        │
                        ├─ reference interpreter → replay and exploration
                        └─ with a finite domain → Quint / Apalache or TLA+ / TLC
```

Every update reads the same pre-state.
`enabled` lists matching actions in declaration order and `step` selects the first match.
A disabled call raises.
The determinism check detects overlaps even when two actions produce identical states.

The [conformance suite](conformance/README.md) compares canonical exports, selected actions, failures and successors.
For the [counter](examples/counter/README.md) and [turn](examples/turn/README.md), the runtime comparisons cover all 168 and 2,279 reachable queries respectively within their declared domains.
The [finite refinement checks](docs/preservation.md#direct-refinement-and-state-projection) compare completed calls and allow hidden steps that preserve a declared projection.
The [preservation contract](docs/preservation.md) explains when this evidence transfers to an application.

## Check the evidence

Run commands from the repository root.
The Python and TypeScript checks also require [uv](hosts/python/README.md).
The TypeScript shell adds Node and the TypeScript compiler.

| Question | Command |
| --- | --- |
| Do the offline tests, fixtures, negative controls, package checks and five search examples pass? | `nix develop -c make check` |
| Do Fennel and Hy agree across Lua and Python? | `nix develop -c make portable` |
| Does JavaScript agree on the shared cases and finite queries? | `nix develop .#typescript -c make typescript-check` |
| Do the generated Quint models pass simulation, Apalache checks, fixtures and mutations? | `nix develop -c make models` |
| Do all the offline checks, Quint checks and external verifier tests pass? | `nix develop -c make check-machines` |
| What does TLC find from initialization and from invariant states? | `nix develop -c make tlc` |
| Do the counter's native decisions agree with Quint and TLC? | `nix develop -c make correspondence` |
| Do the Hy counter models and pinned Queens comparison pass? | `nix develop -c make portable-models` |
| Do the TypeScript checks, isolated consumer and model comparisons pass? | `nix develop .#typescript -c make typescript` |
| Do the [counter properties](examples/counter/verify.fnl) hold natively and agree with TLC? | `nix develop -c make verify-tlc` |
| Do accepted turn replies satisfy the steering rule and stop only in allowed phases? | `nix develop -c make verify-tlc MACHINE=examples/turn` |
| Does Chord eventually stay ideal under each scheduler? | `nix develop -c make chord-progress` |
| Do the separate Lean theorems check? | `nix develop -c make proofs` |

For targeted runs, use `MACHINES=examples/counter` with `make models`, `CASE=turn` with `make typescript-check` or `EXAMPLE=chord` with `make examples`.
See the [documentation guide](docs/README.md) for the assumptions behind each result.

## Worked examples

Run `nix develop -c make examples` for the five offline searches.
[Reproduction instructions](examples/README.md) cover individual runs, trace replay and pinned reference downloads.

| Problem | Local result | Independent reference comparison |
| --- | --- | --- |
| [N-Queens](examples/problems/queens.fnl) | 92 distinct eight-queen solutions | Exact solutions at N=4 |
| [Two-phase commit](examples/problems/commit.fnl) | 56 states and a stalled coordinator witness | All 12 participant pairs |
| [Klotski](examples/problems/klotski.fnl) | Shortest path of 116 one-cell moves | Legal successor sets at four positions |
| [Single-decree Paxos](examples/problems/paxos.fnl) | Agreement in 3,921 states | All 169 vote and choice projections |
| [Chord](examples/chord/README.md) | A split in the original protocol and one ordered ring in every reachable corrected state at two bounds | Three original Alloy traces and 27 scheduled corrected transitions |

Use `nix develop -c make examples-tlc` for the first four reference comparisons and `nix develop .#alloy -c make chord-alloy` for Chord.

## Use it from another project

Each release has a [package for Fennel, Hy and TypeScript](docs/releases.md).
You can also install from a checkout, as below.

In the Nix development shell, run `make install PREFIX="$HOME/.local"` from this checkout.
Include the installed [GNU Make rule](hosts/fennel/package/build.mk.in) in the consumer's Makefile.

```make
include $(HOME)/.local/share/lua/5.4/lemma-machines/build.mk
$(eval $(call lemma_machine,machine.lua,machine.fnl))
```

Run `make machine.lua` in the consumer project.
The rule tracks compiler and machine changes, and a failed build leaves the previous Lua module usable.
See the [installation guide](docs/machine-language.md#using-the-library-outside-this-repository) for custom prefixes and rebuilds.

To install the optional verifier, run `make install-verifier PREFIX="$HOME/.local"` from this checkout.
From the consumer project, run `"$HOME/.local/bin/lemma-verify" machine.fnl domain.fnl` with Fennel, Quint, Apalache and Bash on the executable search path.
The [verifier](docs/machine-language.md#checking-an-external-project) reports simulation, bounded safety and induction separately.

For other hosts, see the [standalone Python commands](hosts/python/README.md#python-alone) and the [typed Node application](hosts/typescript/README.md#run-the-application).

## Scope and limitations

Use trusted machine sources and domain files.
Integer overflow is an evaluation failure, which the [checked macro](docs/machine-language.md#checked-execution) and portable adapters report.
The default Lua step skips that check and trusts its caller.
The [language reference](docs/machine-language.md#unsupported) and [TypeScript capture rules](hosts/typescript/README.md#what-is-captured) describe the supported syntax.

Model proofs cover the chosen domains and assumptions.
The [batch example](examples/batch/README.md) shows when a machine can replace a handwritten Quint or TLA+ model and when it cannot.
The [mailbox example](examples/mailbox/README.md) has queues with no limit in production and a small one in each check.
The [Fennel verification grammar](docs/verification-grammar.md) supports finite temporal checks under explicit scheduling and fairness assumptions.
Transition properties cover accepted steps, so a separate contract is needed to require acceptance.
Nested temporal formulas can require exponentially many states.
Finite safety refinement leaves progress under the caller’s scheduler open.
Compiler correctness, host effects and general liveness remain open.
The [Lean proofs](docs/preservation.md#mechanized-proofs) cover a small stack compiler and handwritten counter definitions.
The project originated in [fen](https://github.com/acmiyaguchi/fen/tree/f178cbff62e47bb05a7081be3b78a2abf03700eb) under the [MIT license](LICENSE) and runs independently of that checkout.

Start with the [documentation guide](docs/README.md) or the [contributor exercises](docs/contributing.md).
Contributors and coding agents should read [AGENTS.md](AGENTS.md).

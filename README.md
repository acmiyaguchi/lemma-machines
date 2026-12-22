# Lemma Machines

Write a state machine once, run it as ordinary code and model check the same source.

Machines are written in [Fennel](hosts/fennel/README.md), [Hy](hosts/python/README.md) or [TypeScript](hosts/typescript/README.md).
They compile to plain Lua, Python or JavaScript, and to models that Quint, Apalache and TLC can check.
The project is experimental.

## Motivation

Many systems have a small core that everything else depends on, and that core is often a state machine.
It should keep its promises whatever inputs arrive, and its behavior should be possible to understand on its own.

Good tools exist for this.
TLA+ describes concurrent systems, Alloy describes relations and their constraints, and Quint offers readable models with reproducible traces.
In each case the model is usually separate from the program, and keeping the two in agreement takes continued effort.
[Rattle](https://github.com/anthropics/rattle), released by Anthropic in December 2026, takes another approach: a Rust-like language in which programs carry proofs down to the machine code.

Lemma Machines explores a lighter option.
Lisps such as Fennel and Hy let a library read code as data before it runs.
A single declaration can therefore be both the program and the specification that a checker explores, with no second description to maintain.

TypeScript adds a different strength, since its compiler rejects some mistakes before any checker runs.
All three languages produce the same small [intermediate representation](ir/README.md), which defines what a machine means.

## A machine

This machine gives out a limited budget, one call at a time.

```fennel
(defmachine budget
  (state {:phase (enum :ready :running) :left int})
  (input :call {:cost int})
  (input :finished {})
  (output :run {:cost int})
  (init [limit int] (requires (>= limit 0))
    {:phase :ready :left limit})

  (action run :call
    (and (= state.phase :ready) (> input.cost 0) (<= input.cost state.left))
    {:phase :running :left (- state.left input.cost)}
    (emit :run {:cost input.cost}))
  (action finish :finished (= state.phase :running)
    {:phase :ready})

  (invariant never-overspent (>= state.left 0)))
```

A step takes a state and an input, and returns a new state plus the work to do, here `run`.
It performs no effects itself, so the host program stays in charge of the outside world.

A checker needs to know how far to look, so a [short file](examples/budget/domain.fnl) gives ranges for the numbers.

```sh
nix develop -c fennel verification/machines/native.fnl examples/budget/policy.fnl examples/budget/domain.fnl
```

```text
PASS budget: 7 reachable states, 1 invariants
```

Deleting `(<= input.cost state.left)` removes the check that a call is affordable.
The checker then reports the shortest way to break the invariant.

```text
FAIL budget: 4 reachable states, 1 invariants, invariant never-overspent
  start -> {:left 0 :phase "ready"}
  {:cost 1 :type "call"} -> {:left -1 :phase "running"}
```

The compiled Lua is a few `if` statements on plain tables, and it needs neither this library nor a solver.

## How it fits together

```text
Fennel ─────┐                  ┌─ runs as       Lua, Python, JavaScript
Hy ─────────┼─→ one typed IR ──┤
TypeScript ─┘                  └─ checked by    built-in explorer
                                                Quint and Apalache
                                                TLA+ and TLC
```

- **The language** has records, arrays, queues, choices and outputs. Most of these are [compiled away](docs/machine-language.md), and a queue becomes an ordinary list.
- **Refinement** checks that a detailed machine [still follows a simpler one](docs/preservation.md#direct-refinement-and-state-projection).
- **Properties over time**, such as "every request is eventually answered", have their own [small grammar](docs/verification-grammar.md).
- **An independent interpreter** runs beside the compiled code to catch compiler mistakes.

There is no Alloy output yet.
Alloy is used to [cross-check one example](examples/chord/README.md#alloy-comparison).

## What a check means

- A pass covers the ranges in the domain file, and says nothing beyond them.
- The compiler is tested heavily but is not proved correct.
- One source removes drift between model and code. It cannot show that the policy is the intended one, so [state important rules separately](docs/steering-contract.md).
- The machine is checked, and the program around it is not.
- Compiling a machine can run code from its files, so use only trusted sources.

TLA+ or Quint is a better fit when a design involves many processes or has no code yet.
Rattle or a proof assistant is a better fit when the program itself needs a proof.

## Use it

Each release has [a package for Fennel, Hy and TypeScript](docs/releases.md).
The packages are needed only while building in Fennel and TypeScript, and at run time too in Hy.
Installing from a [checkout](docs/machine-language.md#using-the-library-outside-this-repository) also works.

## Where to go next

| Goal | Read |
| --- | --- |
| Write a first machine | [Tutorial](docs/machine-language.md#tutorial-a-capped-counter) |
| See a realistic policy | [Which tool calls may run?](examples/approval/README.md) |
| See harder problems | [Paxos, Chord, two-phase commit and puzzles](examples/README.md) |
| Understand the math | [A reading path](docs/README.md#the-math-in-order) |
| Know exactly what is checked | [Evidence and limits](docs/evidence.md) |

The project began as an experiment in [fen](https://github.com/acmiyaguchi/fen/tree/f178cbff62e47bb05a7081be3b78a2abf03700eb) and is available under the [MIT license](LICENSE).

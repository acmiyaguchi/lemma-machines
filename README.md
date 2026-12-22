# Lemma Machines

Write a state machine once, run it as ordinary code and model check the same source.

You write the machine in [Fennel](hosts/fennel/README.md), [Hy](hosts/python/README.md) or [TypeScript](hosts/typescript/README.md).
It compiles to plain Lua, Python or JavaScript, and to models that Quint, Apalache and TLC can check.
The project is experimental.

## Why I built this

I am building a larger system, and I want a core whose behavior I can understand.
The core is a set of state machines, and I want to know that they keep their promises whatever inputs arrive.

There are good tools for this.
TLA+ describes concurrent systems, Alloy describes relations and their constraints, and Quint makes models and traces pleasant to work with.
But the model is usually one document and the program is another, and someone has to keep them saying the same thing.
[Rattle](https://github.com/anthropics/rattle), which Anthropic released in December 2026, takes another path: a Rust-like language where programs carry proofs down to the machine code.

I wondered how far a small dynamic language could go.
Lisps such as Fennel and Hy let a library read your code as data before it runs.
So one declaration can be the program and also the specification that a checker explores.
There is no second description to drift away from the first.

TypeScript came later, for the opposite reason.
Its compiler can reject some mistakes before any checker runs.
All three languages turn into the same small [intermediate representation](ir/README.md), and that is where a machine gets its meaning.

## A machine

This one gives out a limited budget, one call at a time.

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
It performs no effects itself, so your program stays in charge of the outside world.

A checker needs to know how far to look, so a [short file](examples/budget/domain.fnl) gives ranges for the numbers.

```sh
nix develop -c fennel verification/machines/native.fnl examples/budget/policy.fnl examples/budget/domain.fnl
```

```text
PASS budget: 7 reachable states, 1 invariants
```

Now forget the check that the call is affordable, by deleting `(<= input.cost state.left)`.
The checker finds the shortest way to break the promise.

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

- **The language** has records, arrays, queues, choices and outputs. They are [compiled away](docs/machine-language.md) before anything runs or is checked.
- **Refinement** lets you check that a detailed machine [still follows a simpler one](docs/preservation.md#direct-refinement-and-state-projection).
- **Properties over time**, such as "every request is eventually answered", have their own [small grammar](docs/verification-grammar.md).
- **An independent interpreter** runs beside the compiled code to catch compiler mistakes.

There is no Alloy output yet.
Alloy is used to [cross-check one example](examples/chord/README.md#alloy-comparison).

## What a check means

- A pass covers the ranges you gave, and says nothing beyond them.
- The compiler is tested heavily but is not proved correct.
- One source removes drift between model and code. It cannot tell you that the policy is the one you wanted, so [state important rules separately](docs/steering-contract.md).
- The machine is checked, and the program around it is not.
- Compiling a machine can run code from its files, so only use ones you trust.

Reach for TLA+ or Quint directly when the design involves many processes or has no code yet.
Reach for Rattle or a proof assistant when you need proofs about the program itself.

## Use it

Each release has [a package for Fennel, Hy and TypeScript](docs/releases.md).
You need it while building, and a [checkout](docs/machine-language.md#using-the-library-outside-this-repository) works too.

## Where to go next

| I want to | Read |
| --- | --- |
| Write my first machine | [Tutorial](docs/machine-language.md#tutorial-a-capped-counter) |
| See a realistic policy | [Which tool calls may run?](examples/approval/README.md) |
| See harder problems | [Paxos, Chord, two-phase commit and puzzles](examples/README.md) |
| Understand the math | [A reading path](docs/README.md#the-math-in-order) |
| Know exactly what is checked | [Evidence and limits](docs/evidence.md) |

The project began as an experiment in [fen](https://github.com/acmiyaguchi/fen/tree/f178cbff62e47bb05a7081be3b78a2abf03700eb) and is available under the [MIT license](LICENSE).

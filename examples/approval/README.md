# Which tool calls may run?

An agent wants to read files, write them and run shell commands.
The [policy](policy.fnl) runs what is allowed, asks a person about the rest and refuses calls that arrive too fast.
It is written in [Fennel](policy.fnl), [Hy](policy.hy) and [TypeScript](policy.ts), and all three give the same machine.

```sh
nix develop -c make install-verifier PREFIX="$HOME/.local"
lemma-check examples/approval/policy.fnl examples/approval/domain.fnl
```

The policy holds a set of allowed tools, a queue of waiting calls and a credit that refills with time.
Each step also returns what the host must do: `run`, `ask` or `refuse`.
The host keeps each call's arguments and performs the effect.

The [domain](domain.fnl) allows two waiting calls and three call numbers, for this check only.
The check covers 126 states and takes about a second.
It says nothing about longer queues.

A policy can keep every law about its state and still tell the host the wrong thing.
The [test](approval_test.fnl) therefore remembers which calls were asked about and which tools a person allowed, without looking at the state.
It catches four planted faults that the laws miss, such as a denied call that runs.

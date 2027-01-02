# Replacing a handwritten model

A policy usually ends up written twice, once in Fennel and once in Quint or TLA+, with tests to keep the copies together.
This example keeps one policy that the application runs and checks it directly.

| File | Role |
| --- | --- |
| [`policy.fnl`](policy.fnl) | The machine an application ships, and a checking block with the runtime's promises, a record of what really happened, and the laws |
| [`verify.fnl`](verify.fnl) | Rules about steps and eventual behavior |
| [`domain.fnl`](domain.fnl) | Up to three tasks and three at once |

```sh
nix develop -c make install-verifier PREFIX="$HOME/.local"
lemma-check examples/batch/policy.fnl examples/batch/domain.fnl \
  --properties examples/batch/verify.fnl
```

The check needs only Fennel.
It explores 5,014 states and compares every offered call with the compiled policy.
The [test](batch_test.fnl) plants faults in the policy and requires each to be caught.

## What the checking block adds

The policy knows only counters, so it cannot state that a finished task always gets an answer.
Its [checking block](../../docs/machine-language.md#checking-blocks) adds the task list that such a law needs.
`assume` says what the runtime promises, `track` records what happened, and `commit` is an event the policy never sees.
Generated code has none of it.

There is no second copy to disagree with, so a wrong decision is caught only if it breaks a law.
Write a law for each decision that matters, and plant a fault to see that it works.

## When this replaces Quint or TLA+

| You need | Use |
| --- | --- |
| Invariants and step rules for a policy the application runs | A machine and `lemma-check` |
| Laws about history or an adversarial caller | A checking block, as here |
| One policy under several different callers | A system for each and `--refines` |
| Eventual behavior with fairness per input, in a finite domain | A companion and `lemma-check` |
| Safety at any depth within the domain | Exhaustive `lemma-check`, or induction with `lemma-verify`, which runs Quint and Apalache for you |
| Queues without a limit, checked up to a small length | A machine with a [queue](../mailbox/README.md) and `lemma-check` |
| Maps with open-ended keys, whole histories or a spec with no Fennel counterpart | Quint or TLA+ |
| Several processes with shared channels | One machine for the whole system as in [Chord](../chord/README.md), or Quint or TLA+ if that becomes unwieldy |
| A result for every size, not only the domain | A proof by other means |

`lemma-verify` proves ten steps of this machine but rejects its laws as an induction, because they also allow states no run reaches.
The exhaustive check does not need them to be inductive.

You no longer write Quint or TLA+ for the first six rows, but both remain useful as independent checkers of the generated models.

## Bounded correspondence with Quint and TLC

Run `nix develop -c make batch-correspondence` for the reproducible comparison.
It takes tens of seconds on a development machine and requires Quint and TLC.
The commands use temporary generated models.
The [domain](correspondence-domain.fnl) fixes `n = 2`, uses `cap = 1` or `cap = 2` and resume indices 1 and 2, and retains the checking block's three task slots.
It explores the complete finite reachable graph.
The graph has two initial states, 494 states, 9,880 input queries, 9,231 disabled queries, and 649 allowed labeled edges.

The native reference interpreter explores the checked IR and compares every query with the compiled policy plus the checking-block adapter.
Quint independently evaluates its generated acceptance, action, and successor definitions on every native state and input, including disabled inputs.
TLC explores the generated TLA+ graph and compares roots and labeled edges in both directions, preserving each input choice before projecting state.
TLC omits disabled edges, while Quint checks them explicitly.
The generated successor for a disabled input is a fallback and does not constitute a transition.
Array slots and options are flattened into IR fields and mapped to backend literals, and the comparison checks the parameter and input domains as well as all state fields.

The [handwritten witnesses](correspondence_test.fnl) exercise the withheld out-of-order resume and premature round, successful round completion and settlement, and cancellation followed by settlement of the completed prefix.
The negative control changes the source's resume-order assumption so that index 2 is admitted while both children are running and index 1 has yet to resume.
The generated Quint assertion detects that disagreement.
The full example's native law checks and planted policy faults cover a larger domain, while the [counter correspondence](../../verification/correspondence/check.fnl) also checks TLC edge mutations.

The interpreter, compiled-policy adapter, Quint and TLA+ exports all share the frontend and checked IR, so agreement cannot establish that the source was elaborated as intended.
The witnesses provide independent expectations for selected behavior.
The comparison covers this finite domain and leaves runtime scheduling and the application's task implementation outside its scope.
These finite checks establish safety and transition-relation correspondence.
Claims of eventual completion require the fairness assumptions described in [verify.fnl](verify.fnl).

# Replacing a handwritten model

A policy usually ends up written twice, once in Fennel and once in Quint or TLA+, with tests to keep the copies together.
This example keeps one policy that the application runs and checks it directly.

| File | Role |
| --- | --- |
| [`policy.fnl`](policy.fnl) | The machine an application ships |
| [`system.fnl`](system.fnl) | The policy with any runtime that follows its protocol, a record of what really happened, and the laws |
| [`refine.fnl`](refine.fnl) | How a system step maps to a call of the shipped policy |
| [`verify.fnl`](verify.fnl) | Rules about steps and eventual behavior |
| [`domain.fnl`](domain.fnl) | Up to three tasks and three at once |

```sh
nix develop -c make install-verifier PREFIX="$HOME/.local"
lemma-check examples/batch/system.fnl examples/batch/domain.fnl \
  --properties examples/batch/verify.fnl --refines examples/batch/refine.fnl
```

The check needs only Fennel.
It explores 5,014 states and compares 6,476 steps with the compiled policy.
The [test](batch_test.fnl) plants faults in both files and requires each to be caught.

## Why there are two machines

The policy knows only counters, so it cannot state that a finished task always gets an answer.
The system adds the task list that such a law needs, and its guards say what the runtime promises.
It repeats the policy's decisions, and the refinement check fails if the two differ on any reachable call.
Nothing is copied by hand without a check.

## When this replaces Quint or TLA+

| You need | Use |
| --- | --- |
| Invariants and step rules for a policy the application runs | A machine and `lemma-check` |
| Laws about history or an adversarial caller | A second machine and `--refines`, as here |
| Eventual behavior with fairness per input, in a finite domain | A companion and `lemma-check` |
| Safety at any depth within the domain | Exhaustive `lemma-check`, or induction with `lemma-verify`, which runs Quint and Apalache for you |
| Queues without a limit, checked up to a small length | A machine with a [queue](../mailbox/README.md) and `lemma-check` |
| Maps with open-ended keys, whole histories or a spec with no Fennel counterpart | Quint or TLA+ |
| Several processes with shared channels | One machine for the whole system as in [Chord](../chord/README.md), or Quint or TLA+ if that becomes unwieldy |
| A result for every size, not only the domain | A proof by other means |

`lemma-verify` proves ten steps of this system but rejects its laws as an induction, because they also allow states no run reaches.
The exhaustive check does not need them to be inductive.

You no longer write Quint or TLA+ for the first five rows, but both remain useful as independent checkers of the generated models.

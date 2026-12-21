# A queue without a limit

A session runs one turn or one job at a time, while lines and jobs wait for it.
The [policy](policy.fnl) decides who goes next, using queues that can grow to any length in production.
The runtime keeps the text of each line and the policy works with their numbers.

```sh
nix develop -c make install-verifier PREFIX="$HOME/.local"
lemma-check examples/mailbox/policy.fnl examples/mailbox/domain.fnl
```

The [domain](domain.fnl) limits each queue to two items for this check only.
Its `:stop-outside` setting checks the step that takes a run past that limit, then stops following the run.
The check covers 4,332 states and takes about half a minute.
Add `--properties examples/mailbox/verify.fnl` for the [rules about each call](verify.fnl), which take about another minute.

A pass does not cover a third waiting line.
The [test](mailbox_test.fnl) also runs the policy with 1,000 lines and requires each planted fault to break a law.

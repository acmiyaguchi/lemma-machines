# A steering contract over observed transitions

This note answers [#4](https://github.com/acmiyaguchi/lemma-machines/issues/4).
The question is whether a short contract over pre-state, input and post-state can catch the steering mutant without restating the whole turn machine.
Both generated backends and every generated invariant accept that mutant.
The answer is yes for this defect, within the bounded exploration described below.
The handwritten [steering fixtures](../spec/machines/fixtures/cases/steering.fnl) stay unchanged and remain an independent check.

## The contract

The [contract](../spec/machines/turn/contract.fnl) reads only the values a backend reports.
It never reads the machine source, the IR, action names or a generated model.

A reply dispatches tools when it carries calls and the provider did not abort.
A length stop with calls still dispatches.

**Precondition.** All of the following hold:

- `pre.phase = request`;
- the input is a reply with `steered? = true`;
- `input.stop` is not `error`;
- the reply dispatches no tools: it has no calls, or it stopped with `aborted`.

**Conclusion.** The reply is accepted and:

- `post.phase = poll`;
- `post.remaining = pre.remaining - 1`;
- `post.refusals = 0`;
- `post.disabled?`, `post.error` and `post.cap?` equal their values in the pre-state.

A rejected reply violates the contract.
A *witness* is a transition that meets the precondition and starts with `pre.refusals >= 1`.
A witness makes the reset observable.
The precondition alone can hold with zero earlier refusals, and then the reset cannot be seen.

## Counterexamples to overbroad rules

Each variant below drops or weakens one conjunct of the precondition.
The original machine refutes each variant on the same exploration, so the conjunct is needed.
[`contract_test.fnl`](../spec/machines/turn/contract_test.fnl) asserts that each counterexample exists.

| Variant | Counterexample in the original machine |
| --- | --- |
| Any steered non-error reply resets refusals | A newly refused tool call with tools disabled: a steered `tool-use` reply moves to `refuse` with one refusal, because the refusal counts itself. A dispatching reply with tools enabled moves to `execute` instead of `poll`. |
| Dispatch means `stop = tool-use` | A `length` stop with calls still dispatches and never polls. |
| Steered error replies included | An error reply moves to `failed`, keeps its refusals and budget and records an error. |
| Unsteered replies included | An unsteered poll keeps the earlier refusal. |
| Any phase | Outside `request`, a reply has no transition. |

The precondition can also be too narrow.
Writing "no calls" in place of "dispatches no tools" would skip aborted replies that carry calls.
The original machine treats those replies as polls.

## Evidence

[`contract.observe`](../spec/machines/turn/contract.fnl) explores the turn machine breadth-first.
It uses the same initial states and inputs as the differential replay: limits 1, 2, 3 and 7, every tool choice, and every input in [`space.fnl`](../spec/machines/turn/space.fnl).
It records every transition, including rejected inputs.
The exploration does not expand a successor with a negative budget.
The original machine never reaches such a state, and without the cutoff the exploration of a budget mutant would never terminate.

| Run, on both the compiled and interpreter backends | Observed transitions | Meet the precondition | Witnesses | Violations |
| --- | --- | --- | --- | --- |
| Original machine | 5547 | 200 | 60 | 0 |
| Steering mutant (`survives` row of [`mutants.tsv`](../spec/machines/turn/mutants.tsv)) | | | | 60, all at `post.refusals` |

The [JavaScript comparison](preservation.md#what-carries-over-to-turn) runs this same contract over a smaller domain with limits 1–3.
Use `nix develop .#typescript -c make typescript-check CASE=turn` to check 2,279 observed queries, 80 applicable transitions and 20 witnesses.
The original has zero violations and the edited TypeScript source has 20 at `post.refusals`.

A typical witness disables tools, refuses one call and continues the request.
The next steered stop reply then runs:

```text
pre   {:phase :request :remaining 1 :disabled? true :refusals 1}
input {:type :reply :stop :stop :calls? false :steered? true}
post  original {:phase :poll :remaining 0 :disabled? true :refusals 0}
      mutant   {:phase :poll :remaining 0 :disabled? true :refusals 1}
```

The other five mutants in `mutants.tsv` all satisfy the contract.
The generated invariants or the determinism check catch those mutants.
This result shows that the contract restates one rule, not the whole machine.

Run the contract on its own:

```sh
nix develop -c busted --loaders=lua,fennel --helper=scripts/busted-helper.lua --pattern=_test spec/machines/turn
```

`nix develop -c make check` runs the contract as part of the Busted suite.

## Comparison with fen's handwritten policy

This repository does not include fen.
The comparison rests on what this repository says about fen.
In fen, production runs a handwritten turn machine.
`spec/core/turn/policy.qnt` is an independent Quint reference for the whole policy, and conformance tests compare the two.

| | fen's handwritten policy | This contract |
| --- | --- | --- |
| What it restates | Every phase, guard and update of the turn policy | One rule: the steered polling reply |
| Size | A second complete machine | About twenty lines of predicate, plus a generic exploration |
| Defects it can catch | Any behavioral difference from the intended policy within its domain, including those the invariants already catch | Only defects that change a steered, non-dispatching, non-error reply in `request` |
| When a policy change needs an edit | Any change to the policy | Only a change to the steering, polling or budget rule |
| How a disagreement is reported | Which of the two machines is wrong must be decided by hand | One transition and the clause it breaks |

The contract is cheaper to maintain because it changes only when its rule changes.
It is weaker evidence than a full reference.
It is silent about every transition outside its precondition.
For example, a mutant that keeps refusals only after a steered *execution* satisfies the contract.
The handwritten fixtures [`steered-execute-forgives-refusal`](../spec/machines/fixtures/cases/steering.fnl) and `steered-refusal-counts-from-zero` would catch it.
Companion clauses for the steered refusal and the steered execution would close that gap at similar cost.
Clauses like these are a middle ground between invariants, which constrain single states, and a full reference.

## Model-level property versus compiler correctness

The contract is a property of the machine's behavior.
It relates two states and an input.
Generated invariants constrain one state at a time, so they cannot express the contract.
This is why the mutant survives them.
The contract is checked on the observed behavior of both executing backends over a finite exploration.
That result does not prove the property for other budgets or for inputs outside `space.fnl`.
No generated Quint or Apalache result covers it, because the model adapter has no transition properties yet.

Running the contract on the compiled backend and on the interpreter shows that each backend's behavior satisfies the rule.
The run does not show that the emitter is correct.
The [differential replay](machine-language.md#differential-replay) provides evidence of agreement between the backends.
The [Quint proofs](machine-language.md#authoring-and-verification-workflow) cover the stated domain of the generated model, not the compiled Lua.
A shared elaboration mistake that breaks the steering rule violates the contract on both backends.
Shared mistakes outside the precondition do not.

## What remains trusted

- **The contract's reading of fen's intent.** In particular, its definition of tool dispatch duplicates the machine's `tools?` helper. A shared misunderstanding of dispatch would pass both.
- **The exploration.** It covers the initial tuples, the input enumeration in `space.fnl` (one probe value for error text), the negative-budget cutoff and the breadth-first search itself.
- **The fixture backend interface** in [`runner.fnl`](../spec/machines/fixtures/runner.fnl), Fennel and Lua.
- **The state encoding.** The contract names fields such as `:refusals` and phases such as `:poll`. A renamed field fails the contract loudly rather than silently.

## Open questions

- Should the model adapter accept transition properties, so Apalache can prove a contract like this for every budget in a domain?
- Should steered refusals and steered executions get companion clauses, or should the handwritten fixtures stay the only check for them?
- Can contracts be written once and checked against fen's production machine without changing fen?

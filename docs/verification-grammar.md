# Fennel verification grammar

Write a verification companion alongside a trusted [machine module](machine-language.md).
The [verifier](../verification/machines/verify.fnl) reads `defenvironment`, `defproperty` and `verify` as data, without evaluating the companion as Lua or importing it into production.

A machine defines which steps are possible.
An environment selects the executions to consider.
A property states what must hold on every selected execution.
The same machine and property can be checked under several environments.

## Run it

From the repository root, check the [capped counter](../examples/counter/machine.fnl) and its [companion](../examples/counter/verify.fnl).

```sh
nix develop -c make verify
nix develop -c make verify-tlc
nix develop -c make check-spec-tlc
```

The first command checks three claims over 21 reachable states from three initial states.
The second also runs TLC for each property.
The third runs the [verification tests](../verification/spec/check_test.fnl) with TLC comparisons, including expected failures.
Use `MACHINE=path/to/directory` for a directory containing `machine.fnl` and `verify.fnl`, or set `SOURCE` and `SPEC` separately.

## Worked example

This [small counter](../examples/progress/counter.fnl) can either increment or wait.
Its machine uses the existing [statement grammar](machine-language.md#statements).

```fennel
(import-macros {: defmachine} :lemma-machines.macros)

(defmachine counter
  (state {:count int :limit int})
  (input :increment {})
  (input :wait {})
  (init [limit int] (requires (> limit 0))
        {:count 0 :limit limit})
  (action advance :increment (< state.count state.limit)
          {:count (+ state.count 1)})
  (action idle :wait true {:count state.count}))
```

The [companion file](../examples/progress/properties.fnl) refers to the machine by name.
The keyword `:increment` names the input tag, while `advance` names the action.

```fennel
(defenvironment unrestricted
  (parameters {:limit (range 1 3)})
  (domain {:count (range 0 3) :limit (range 1 3)}))

(defenvironment counting
  (parameters {:limit (range 1 3)})
  (domain {:count (range 0 3) :limit (range 1 3)})
  (weak-fair :increment))

(defproperty bounded
  (always (<= state.count state.limit)))

(defproperty reaches-limit
  (eventually (= state.count state.limit)))

(defproperty stays-finished
  (eventually (always (= state.count state.limit))))

(verify counter (under unrestricted) (check bounded reaches-limit))
(verify counter (under counting) (check bounded reaches-limit stays-finished))
```

Both environments satisfy `bounded`.
Repeating `:wait` forever refutes `reaches-limit` under `unrestricted`.
Below the limit, `:increment` stays enabled through every wait, so weak fairness under `counting` forces an increment eventually.
Every increment decreases the remaining distance by one and no step can decrease the count.
Both progress claims therefore hold, with no bound on waiting time.

The following command intentionally exits unsuccessfully because one of the five checks fails.

```sh
SHOW_TRACE=1 nix develop -c make verify-tlc SOURCE=examples/progress/counter.fnl SPEC=examples/progress/properties.fnl
```

The verifier prints the start of the checked suffix and the start of the repeating loop as step counts from initialization.
With `SHOW_TRACE=1` it also prints the replayed [v1 trace](../ir/README.md), including input payloads.
A terminal witness repeats the final state without further calls.
A failed property, infeasible root, unreachable leads-to trigger or checker error gives a nonzero exit.
The implementation treats an unreachable trigger as a coverage failure even when the implication is mathematically true.

## Syntax

The grammar describes forms after the Fennel reader has parsed them.
Quoted text is literal syntax, parentheses outside quotes group productions, and `|` separates alternatives.
The suffixes `?`, `*` and `+` mean optional, zero or more, and one or more.
Whitespace and comments follow Fennel rules.

```ebnf
machine      = "(" "defmachine" name statement+ ")" ;
companion    = (environment | property)* verification+ ;
verification = "(" "verify" name "(" "under" name ")" "(" "check" name+ ")" ")" ;

environment  = "(" "defenvironment" name clause* ")" ;
clause       = "(" "parameters" bounds ")"
             | "(" "domain" bounds ")"
             | "(" "inputs" bounds ")"
             | "(" "stop-outside" ")"
             | "(" "after-churn" tag+ ")"
             | "(" "schedule" "(" "drain" tag* ")" "(" "round-robin" tag+ ")" ")"
             | "(" "weak-fair" tag+ ")"
             | "(" "strong-fair" tag+ ")"
             | "(" "assume" formula ")" ;
bounds       = "{" (keyword extent)* "}" ;
extent       = "(" "range" integer integer ")" | "[" literal+ "]" | bounds ;

property     = "(" "defproperty" name obligation ")" ;
obligation   = formula | "(" "on" tag condition conclusion ")"
             | "(" "terminal" predicate ")" ;
formula      = predicate
             | "(" "always" formula ")"
             | "(" "eventually" formula ")"
             | "(" "leads-to" formula formula ")"
             | "(" "implies" formula formula ")"
             | "(" "not" formula ")"
             | "(" ("and" | "or") formula formula+ ")" ;
```

`name` is a Fennel symbol, `keyword` is a keyword literal and `tag` is a keyword naming a declared input variant.
A queue takes nested `bounds` with its `:length` and each item field, or `:item` for scalars.
`stop-outside` stops exploring where a run [leaves the domain](machine-language.md#queues-and-unlimited-runs-in-a-domain), and allows only `on` rules and `always` of a predicate.
`integer` is an integer literal and `literal` is a scalar constant compatible with the bounded field.
`statement` imports the complete [machine statement rules](machine-language.md#statements), including declaration counts and name checks.
`predicate` imports a boolean [invariant expression](machine-language.md#expressions) over the current state and pure helpers.
At formula boundaries, parse the listed logical and temporal heads first, then check remaining expressions as predicates.
Reserve these heads for this use in companion formulas.
Temporal expressions cannot appear inside machine guards, updates or helper arguments.

## Binding and execution

Resolve each `verify` against one machine declaration, one named environment and the listed named properties.
Reject duplicate declarations within a namespace, unresolved names and ill-typed expressions at their source locations.
Check names and predicate types against each referenced machine.
A host function such as Chord's [topology observer](../examples/chord/contract.fnl) needs a separate binding or an equivalent typed predicate before it can appear in a portable formula.

| Clause | Meaning |
| --- | --- |
| `parameters`, `domain`, `inputs` | Bind initializer parameters, state fields and input fields respectively using the [finite domain rules](machine-language.md#numbers-and-check-domains). |
| `after-churn` | Start at every snapshot reachable by any finite machine prefix in the domain, then exclude the listed tags for the whole suffix. |
| `schedule` | Run the first enabled drain tag, otherwise scan turns cyclically from the current cursor and advance past the selected turn. |
| `weak-fair` | Each listed tag continuously enabled from some point must eventually run, on every suffix. |
| `strong-fair` | Each listed tag enabled infinitely often must run infinitely often. |
| `assume` | Restrict the checked executions to those satisfying the formula. |

Allow each bounds clause, `after-churn` and `schedule` at most once.
Ranges are inclusive and nonempty.
Use explicit lists for parameter choices and string values, and ranges for integer fields.
Expand parameter ranges into choices.
Reject duplicate keys, missing required bounds and reachable states outside the domain.
A domain escape is a failed check, never a reason to drop an edge.

By default, start from each successful initializer and allow every enabled input.
With `after-churn`, evaluate all assumptions and properties from the start of the suffix.
A safety claim about the full execution needs a separate check from initialization.
If supplied, the schedule lists must partition the remaining tags, with the cursor initially at the first turn.
Evaluate fairness after scheduling, independently for each tag.
Multiple payloads sharing a tag count toward the same obligation.
Reject unknown, excluded or multiply declared fairness tags.
An enabled step that leaves the state unchanged still counts as an occurrence.

Require continued steps whenever a step is possible.
A terminal state repeats forever without further input occurrences.
Conjoin all assumptions and fairness obligations.
Report empty initial sets and starts with no admissible execution separately from successful checks.
Flag unreachable leads-to triggers as vacuous.
Reject unsupported backend features explicitly.

## Transition and terminal checks

The [turn companion](../examples/turn/verify.fnl) checks a decision independently of its implementation guard.
Run `nix develop -c make verify-tlc MACHINE=examples/turn` to check it and the terminal rule from six initial states.

```fennel
(defproperty steering
  (on :reply
      (and input.steered? (not= input.stop :error)
           (or (not input.calls?) (= input.stop :aborted)))
      (and (= action :reply-poll) (= post.refusals 0)
           (= post.remaining (- pre.remaining 1)))))

(defproperty allowed-end
  (terminal (or (= state.phase :done) (= state.phase :failed))))
```

An `on` condition is a boolean machine expression over `pre` and that tag's `input` fields.
The conclusion may also read `post` fields and the selected `action` name as a string.
The verifier checks every accepted matching transition on admissible runs.
It reports missing coverage when no such transition satisfies the condition.
In a machine with [outputs](machine-language.md#outputs), the conclusion may also use `(emitted :kind)`, the number of outputs of that kind the step emitted.
Constants and arrays keep the names the machine gives them, so `(count post.busy)` and `(for [i 1 n] ...)` work here too.
The [request companion](../examples/turn-requests/verify.fnl) requires `(= (emitted :run-tools) (if (= post.phase :execute) 1 0))` after every reply.

`make models` and `make tlc` also evaluate each checked `on` property inside the generated model, when the companion is `verify.fnl` beside the machine.
There it is named `prop_<name>`, which a mutant row may expect to be violated.
Each model judges every accepted input in every state it reaches, so a self-loop that emits is not mistaken for a stuttering step.
These model checks use `domain.fnl` and ignore the companion's own environment and scheduler.

A disabled call contributes no edge, so use the separate [steering contract](steering-contract.md) to require acceptance itself.
An initializer rejected by a requirement contributes no root.
The differential checker compares rejection behavior and caller-owned arguments before dropping rejected choices.

The `terminal` predicate must hold wherever no input is enabled after domain and scheduler restrictions.
Use `(terminal false)` to require deadlock freedom.
A self-loop counts as an enabled step.
A run without terminal states satisfies this safety requirement.

The [observer](../verification/spec/safety.fnl) splits arrivals by verdict so two actions reaching the same snapshot remain distinguishable.
A breadth-first search finds the earliest violating step from the checked suffix roots with a feasible continuation.
The reported step number includes any preceding churn.
These two forms are standalone obligations.

## Formula semantics

Evaluate a formula at position zero of each selected execution.
The current position counts for both `always` and `eventually`.
Boolean operators have their ordinary pointwise meaning.

| Fennel | TLA+ | Obligation |
| --- | --- | --- |
| `(always P)` | `[]P` | P holds at every position. |
| `(eventually P)` | `<>P` | P holds at some position. |
| `(always (eventually P))` | `[]<>P` | P holds infinitely often. |
| `(eventually (always P))` | `<>[]P` | P eventually stays true. |
| `(leads-to P Q)` | `P ~> Q` | Whenever P holds, Q holds then or later. |

Lower `(leads-to P Q)` to `(always (implies P (eventually Q)))`.
A property is checked independently of the other properties in the same `check` list.
A failed temporal check identifies the start, a finite prefix and a repeating loop, or a terminal state.

## What the check establishes

The [reader](../verification/spec/parse.fnl) binds the companion to exactly one machine and type-checks state predicates in the existing invariant scope.
The [v1 machine IR](../ir/README.md) stays unchanged.
Only named companion properties are checked by this command.
Run the ordinary safety suite separately for machine invariants.

The [graph builder](../verification/spec/graph.fnl) compares compiled Lua and the reference interpreter on initializations and queried inputs.
It retains each reachable state with its scheduler cursor and rejects overlapping guards or out-of-domain states.
The arithmetic follows the default [Lua profile](machine-language.md#numbers-and-check-domains).
Bounds and arithmetic assumptions still matter.

The [native checker](../verification/spec/temporal.fnl) considers possible truth values of temporal subformulas at each vertex.
An eventuality holds now if its operand holds now or the eventuality holds at the next position.
An always formula holds now if its operand holds now and the formula holds next.
The checker looks for reachable cycles satisfying these equations, the fairness obligations and all pending eventualities, including negated always formulas.
This last condition rules out falsely declaring a goal eventual by deferring it forever.
The search can grow exponentially in the number of temporal operators.
A counterexample is replayed through both machine backends.

The [TLC adapter](../verification/tla/progress.fnl) independently translates the formulas and fairness constraints over the same finite graph.
TLC checks the property conditional on the assumptions.
The separate checks for infeasible roots and vacuous triggers run natively.
Agreement checks the temporal algorithms while sharing the graph, scheduling and state predicate evaluations.
It leaves compiler correctness and executions outside the finite environment open.

The [Chord progress interface](progress.md) also supports a host-language goal observer for eventual stability.
Companion formulas can use typed machine predicates and helpers only.
Refinement mappings remain outside this grammar.

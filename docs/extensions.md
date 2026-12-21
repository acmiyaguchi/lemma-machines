# Proposed extensions to sequential machines

These are design sketches for a smaller surface syntax, relational queries, explicit outputs, choices, composition and scheduling.
The [current theory](machine-theory.md) and [language reference](machine-language.md) describe what ships.
The existing [Chord example](../examples/chord/README.md) models a particular network and scheduler using sequential steps.
The proposal below would expose these concepts in the language.

## A small core with a richer surface

The language should cover bounded, deterministic decisions that request effects.
Parsing, unbounded collections, I/O and general computation belong in the host.

Keep few core meanings and rewrite conveniences into them.
Outputs are the only planned addition to the core, because a lost request cannot be observed in the state.

| Concept | Proposed forms |
| --- | --- |
| Data | Scalars, enums and options, plus fixed records and arrays |
| Decisions | `on`, `choose`, `action` |
| Results | State update, `emit` |
| Reuse | `let`, `defn`, `for` |
| Claims | `requires`, `invariant` and the existing transition checks |

Before adding a form, name the example that needs it and the workaround it removes.
Add it to the core only if it cannot be rewritten and makes something newly observable.

### Decisions as a tree

The four reply actions of the [turn policy](../examples/turn/machine.fnl) could share their conditions.

```fennel
(on :reply (= state.phase :request)
  (let [left (- state.remaining 1)
        refusals (if input.steered? 0 state.refusals)]
    (choose
      (= input.stop :error)
      (action reply-error {:phase :failed :error (default input.error "unknown")})
      (not (tools? input.calls? input.stop))
      (action reply-poll {:phase :poll :remaining left :refusals refusals})
      state.disabled?
      (action reply-refuse {:phase :refuse :remaining left :refusals (+ refusals 1)})
      :else
      (action reply-execute {:phase :execute :remaining left :refusals refusals}))))
```

Each branch becomes an ordinary action.
Its guard is the `on` condition, the negation of every earlier branch condition and its own condition, in that order.
Without `:else`, an input that matches no branch is disabled.

Branches of one `choose` cannot overlap, so the determinism check cannot report an accidental priority among them.
Separate actions remain available, and overlap between them is still a defect.

`let` is replaced by its definition where the name is used.
An overflowing binding therefore fails only on a path that uses it.

### One form for repetition

`for` ranges over fixed bounds known when the machine is compiled.
The same form should generate action families, initial array values and conjunctions over every element.
[Chord](../examples/chord/machine.fnl) is the test, because it currently builds these by joining strings.
How a family names its actions and inputs is still open.

### Checking the rewrites

The interpreter and the emitters share the elaborator, so they can agree on a wrong rewrite.
Print the expanded actions on request and compare each form with a handwritten expansion.
Generate small machines that nest the forms and compare every interpretation.
Turn and Chord should become shorter while keeping the same decisions and state counts.

## Relational queries in the style of miniKanren

miniKanren builds a relational language from unification, fresh variables, disjunction and recursion, with most other forms defined on top.
Lemma Machines can share that economy and the habit of asking one definition several questions.

A production step is a function from a state and an input to a successor.
The same action also describes a relation between them, as the contract below states.
A query could leave any part of that relation unknown.

```fennel
;; Which replies make this state fail?
(run* [input post]
  (step {:phase :request :remaining 1 :refusals 0 :disabled? false} input post)
  (= post.phase :failed))
```

Leaving the pre-state unknown would ask what could have led to a result.

| miniKanren | Closest idea here | Difference |
| --- | --- | --- |
| `conde` | Separate actions | Every matching clause contributes answers, whereas overlapping actions are a defect |
| `conda` | `choose` | Both commit to the first match, but `choose` negates earlier conditions explicitly |
| `fresh` | An unknown in a query | Machine expressions contain only known values |
| `run` | A query over the step relation | Production code never searches |

`conda` can lose answers when its test contains unknowns.
The explicit negations keep `choose` meaningful in every query direction, provided the solver evaluates negated conditions correctly.

Keep unknowns and search out of machine declarations.
They would cost the direct Lua step, its determinism and its termination.
Queries belong beside the verification tools as another interpretation of the same IR.

Start by enumerating the finite domain with the reference interpreter, so each query terminates and each answer can be replayed.
Report that answers cover only that domain, and distinguish an arbitrary typed pre-state from a reachable one.
A symbolic engine would also need integer constraints, because unification alone does not solve `remaining > 0`.
Consider one only if enumeration is too slow for a useful question.

## Future example — one question, three interpretations

Suppose a worker releases a resource, acquires it again, then receives a delayed release from its first acquisition.
Checking the worker's name would allow the stale release to free a live resource.
A fresh acquisition token lets the machine distinguish the two requests.

We want to describe this rule once in Fennel and ask three questions.

| Interpretation | Question |
| --- | --- |
| Lua 5.4 | Given this request and token, what changes and what does the caller observe? |
| TLA+ and TLC | Can an interleaving from an initial state let a stale release succeed? |
| Alloy | Is there any well-formed pair of states within scope where a stale release changes ownership? |

The proposed design uses explicitly labeled state machines.
PlusCal-style processes are a surface language.
The common intermediate representation (IR) describes guarded transitions.
It has no built-in concept of a session, provider, presenter or Lua coroutine.

## A proposed semantic contract

A machine declares a state space S, an initial predicate Init and a family of actions.
Write a step as a relation over a pre-state s, action a, input i, explicit choice c, successor t and finite ordered output sequence o.

```text
R(s, a, i, c, t, o) =
    enabled(s, a, i, c)
    and t = update(s, a, i, c)
    and o = emit(s, a, i, c)
```

For the executable fragment, fixing the state, action, input and legal choices determines one result or a disabled action.
The abstract next-state relation ranges over permitted actions, inputs and choices.
An executable initial state likewise needs a constructive initializer or explicit witness satisfying Init.

1. **Transition.** Evaluate the guard and all right-hand sides against one snapshot.
   Commit the whole update together and preserve every unmentioned field.
   A disabled action has no transition.
   A refusal is an enabled transition with an observable output.
   Define error outcomes explicitly and never publish a partially evaluated update.
2. **Projection.** Derive views from authoritative state.
   Record the observations that distinguish an accepted request, a refusal and a silent step.
3. **Composition.** Combine component states with explicit channel state and any declared shared resources.
   One global step selects an enabled action and updates only its declared footprint.
   Specify ordering, capacity, backpressure and ownership for each channel.
   A composition exposes the same transition interface as a primitive.
4. **Refinement.** Give a state projection and an output mapping.
   Each concrete step must match an allowed abstract path with the same projected observations.
   An internal step can stutter only when it preserves the projection and emits nothing visible.
   State progress assumptions separately so infinite internal activity cannot silently discharge a delivery obligation.

### Worked action

Here is a normalized action sketch for one resource.
The state contains an optional owner and a generation that advances on each acquisition.
The environment retains the token it received.

```text
release(worker, token)
  guard   owner = Some(worker) and token = generation
  update  owner := None
  emit    Released(worker, token)

rejectRelease(worker, token)
  guard   owner != Some(worker) or token != generation
  update  unchanged
  emit    Refused(worker, token)
```

After two acquisitions by A with tokens 1 and 2, releasing token 1 must leave A holding token 2 and emit exactly one refusal.
Removing the generation comparison from both guards gives a negative control.
A state-only trace would miss a lost refusal.
Include the initial acquisition, valid release and reacquisition in the reachable trace.
For bounded checks, prohibit generation rollover or model it explicitly.
A proof for a non-wrapping counter does not cover reuse of a machine integer.

## Values and language boundaries

Use opaque identities, booleans, explicitly bounded integers, options, records and finite collections with structural equality.
Derive maps as functional relations and sequences as ordered, indexed values where useful.
Specify index origins, absence, overflow and iteration order before selecting representations.
Reject an unsupported configuration instead of silently inheriting a backend's arithmetic or table semantics.

The executable fragment contains pure, terminating expressions and explicit choices.
An update exchanging x and y reads both old values.
If the surface language permits sequential writes, resolve them through temporaries before lowering.
Keep source locations for diagnostics.
Validate unexpanded machine forms against a closed set of operations.
Reader behavior, the compiler and trusted host code remain outside that restriction.

The property language can quantify over a model domain, relate two states or express temporal obligations.
Properties carry no production cost unless explicitly compiled into monitors.
Add a primitive only when a worked example cannot be expressed safely and clearly by lowering existing constructs.

## Future process layer and cost

Lower a process to its identity, a program counter and locals that survive suspension.
A label selects an atomic action and an await expression contributes a guard.
I/O leaves the machine as an ordered request.
A later input reports completion, including enough identity to handle cancellation and late replies.
Only the host interpreter performs the effect.

A coroutine may drive many steps.
Suspend only between committed actions and preserve every scheduling opportunity required by the contract.
A dispatch loop can avoid a resume per label, but batching across a yield point can change cancellation latency or starve another worker.
Specify what wakes a blocked worker and which continuously enabled actions the driver must eventually schedule.
Distinguish a successful terminal state from deadlock and an unfair infinite execution.

Start with direct Lua dispatch and owned mutable storage.
Allow in-place writes only when aliases, failure paths and observers cannot distinguish them from the snapshot semantics.
Keep the IR, solver dependencies, source maps and debug traces out of the release hot path.
Compare equivalent handwritten Lua, generated dispatch and coroutine-driven execution on scheduling-heavy and state-heavy workloads.
Agree on an overhead budget before measuring.
Report time per committed step, allocations, peak memory, resume counts, blocked work and cancellation latency with tracing disabled.
Record the Lua version, hardware, workload and variation across runs.

## Verification backends and extensions

The [sequential TLA+ backend](tlc.md) checks safety and determinism and replays choices through both execution paths.
The following extensions concern the broader model with outputs and scheduling.

- **TLA+.** Generate Init and a disjunction of actions with explicit frame conditions.
  Represent output occurrences so repeated identical outputs remain distinguishable from stuttering.
  State the finite instance, environmental choices and fairness conditions.
  Replay a TLC counterexample using the same choices and compare every projected step.
- **Alloy.** Start with bounded structural and single-step checks.
  Search separately for an initial violation and for a pair satisfying I(s), R(s,a,i,c,t,o) and not I(t).
  Include well-formedness and frame conditions, and check that the premises have witnesses.
  A failing pair may start from an unreachable state.
  Try to reach it from Init before classifying it as a runtime bug.
  Record atom scopes, integer bit width and overflow handling.
- **Independent checks.** Compare with handwritten expectations and the existing Quint contracts.
  Two backends can agree on the same front-end error.
  Test the frontend with deliberately wrong examples and corrupt one backend at a time to test the comparison harness.
  Report finite exploration, model proofs and observed Lua behavior separately.

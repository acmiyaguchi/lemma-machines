# Documentation guide

## Write and run a machine

| Goal | Where to start |
| --- | --- |
| Learn the syntax | [Tutorial and language reference](machine-language.md) |
| Install a package | [Releases](releases.md) |
| Use a machine in a program | [Fennel and Lua](../hosts/fennel/README.md), [Hy and Python](../hosts/python/README.md), [TypeScript and JavaScript](../hosts/typescript/README.md) |
| Learn from finished policies | [Budget](../examples/budget/policy.fnl), [counter](../examples/counter/README.md), [approval gate](../examples/approval/README.md), [mailbox](../examples/mailbox/README.md), [all examples](../examples/README.md) |
| Run the project's own checks | [Evidence and limits](evidence.md) |

## The math, in order

Each step answers one question and uses only the steps before it.
Steps 1 to 3 are enough to use the library well.

| Step | Question | Idea | Read |
| --- | --- | --- | --- |
| 1 | What is one step? | A state, an input, the first action whose guard holds, and a new state | [From declarations to decisions](machine-theory.md#from-declarations-to-decisions) |
| 2 | What can ever happen? | The set of states reachable from the start | [Reachability and safety](machine-theory.md#reachability-safety-and-progress), [exploration](exploration.md) |
| 3 | What does a pass prove? | An invariant holds in every state reached within the given ranges | [When a result applies to an application](machine-theory.md#when-a-model-result-applies-to-an-application) |
| 4 | Can a check avoid visiting every state? | Induction: true at the start, and kept by every step | [Quint and Apalache](quint.md), [TLA+ and TLC](tlc.md) |
| 5 | Does something good eventually happen? | Temporal logic and fairness | [Verification grammar](verification-grammar.md), [progress in Chord](progress.md) |
| 6 | Does this machine follow a simpler one? | Refinement: each detailed step matches a simple step or changes nothing visible | [Refinement and projection](preservation.md#direct-refinement-and-state-projection) |
| 7 | Can every invariant hold and the policy still be wrong? | Yes, so state rules about steps as well as states | [Steering contract](steering-contract.md) |

### Symbols

| Written | Meaning |
| --- | --- |
| `s`, `i`, `a`, `t` | The state before, the input, the action chosen and the state after |
| `s -- i / a --> t` | In state `s`, input `i` selects action `a` and gives `t` |
| `E(s,i)` | The actions whose guards hold |
| `Post(X)` | Every state one step after a state in `X` |
| `Inv(s)` | The invariant holds in `s` |
| `B(x,s)` | The program's state `x` stands for the model's state `s` |

## The language underneath

Every machine becomes a small typed tree, whichever language it was written in.
Read these to add a language or a checker.

1. [Elaboration](elaboration.md) turns a declaration into the tree.
2. [Expression semantics](semantics.md) says what each expression means, including errors and overflow.
3. [Machine and trace format](../ir/README.md) says how it is written down.
4. [Preservation](preservation.md) follows its meaning into each runtime and model, and lists what [Lean has proved](preservation.md#mechanized-proofs).
5. [Conformance](../conformance/README.md) compares the three languages.

## The project

- [Contributor exercises](contributing.md) add a host, checker or example.
- The [research journal](research-journal.md) has dated findings, and the [roadmap](roadmap.md) has open questions.
- The [extensions note](extensions.md) sketches ideas beyond the shipped language.
- The [compatibility baseline](m8-baseline.md) records an early layout of the test suites.

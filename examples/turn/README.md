# Turn policy

The turn policy models one agent turn, including requests, tool calls, refusals and the request budget.
The [Fennel declaration](machine.fnl), [Hy declaration](machine.hy) and [TypeScript declaration](machine.ts) express the policy for their respective hosts.
The [domain](domain.fnl) bounds limits to 1 through 3, remaining budget to 0 through 3 and refusals to 0 through 2 for the generated model.
The separate steering exploration uses limits 1, 2, 3 and 7 and the choices described in [space.fnl](space.fnl).

```sh
nix develop -c make examples EXAMPLE=turn
nix develop -c make portable CASE=turn
nix develop .#typescript -c make typescript-check CASE=turn
nix develop .#typescript -c make turn-correspondence
```

The targeted example checks the independent [steering contract](contract.fnl) on compiled and interpreted transitions and requires a reachable reset witness.
A steered polling reply must reset earlier refusals.
The steering mutant retains them and violates the independent contract even though the generated state invariants hold.
The contract tests also reject deliberately overbroad preconditions.
Cross-host conformance compares 2,279 bounded turn queries.
The [request example](../turn-requests/machine.fnl) adds what the host must do after each step.
These finite observations do not prove the compiler or unbounded behavior.

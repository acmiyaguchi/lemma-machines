# Capped counter

The capped counter accepts positive additions until it reaches its limit, then stops until reset.
The [Fennel declaration](machine.fnl), [Hy declaration](machine.hy) and [TypeScript declaration](machine.ts) represent the same policy.
The [finite domain](domain.fnl) checks limits 1 through 3, additions 0 through 4 and a manual stop reason, with an eight-step model bound.
The limit must be positive; inputs are assumed to satisfy their declared types.

From the repository root, run:

```sh
nix develop -c make demo
nix develop -c make portable CASE=counter
nix develop .#typescript -c make typescript-check CASE=counter
n```

The compiled demonstration adds five to a counter capped at three and observes `stopped  3  limit` without changing its original state.
The cross-host checks compare the handwritten observations and 168 bounded queries.
The [mutants](mutants.tsv) include an overlapping guard that the determinism check detects; the executable step itself takes the first match.
The finite checks do not prove correctness outside their stated bounds or verify the compiler.

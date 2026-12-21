// Two accepted actions with identical successors expose order-only mistakes.
type State = { count: bigint; flag?: boolean };
type Input = { type: "clear" };

const clear: Machine<State, Input> = {
  name: "clear",
  init: () => ({ requires: [], fields: { count: 0n } }),
  actions: [
    { name: "preferred", input: "clear", guard: () => true, update: () => ({ flag: undefined }) },
    { name: "fallback", input: "clear", guard: () => true, update: () => ({ flag: undefined }) },
  ],
  invariants: {},
};

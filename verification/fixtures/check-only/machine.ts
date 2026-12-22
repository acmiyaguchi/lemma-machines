// The fixture of machine.fnl. What follows the machine belongs to its checking block.
type State = { open: bigint; cap: bigint };
type Input = { type: "take"; id: bigint } | { type: "finish"; id: bigint };

const tickets: Machine<State, Input> = {
  name: "tickets",
  init: (cap: bigint) => ({ requires: [cap > 0n], fields: { open: 0n, cap } }),
  actions: [
    { name: "take", input: "take", guard: state => state.open < state.cap,
      update: state => ({ open: state.open + 1n }) },
    { name: "finish", input: "finish", guard: state => state.open > 0n,
      update: state => ({ open: state.open - 1n }) },
  ],
  invariants: {},
};

const n = 2n;
type Held = FixedArray<typeof n, boolean>;
type CheckState = { held: Held; closed: boolean };
type CheckInput = { type: "close" };

function holds$q(held: Held, id: bigint) {
  return at(held, id, false);
}

const checking: Checking<State, Input, CheckState, CheckInput> = {
  init: (cap: bigint) => ({ requires: [cap <= n], fields: { held: fill(false), closed: false } }),
  assume: [
    { input: "take", holds: (state, input) =>
        !state.closed && input.id > 0n && input.id <= n && !holds$q(state.held, input.id) },
    { input: "finish", holds: (state, input) => holds$q(state.held, input.id) },
  ],
  track: [
    { input: "take", update: (state, input) => ({ held: put(state.held, input.id, true) }) },
    { input: "finish", update: (state, input) => ({ held: put(state.held, input.id, false) }) },
  ],
  actions: [
    { name: "close", input: "close", guard: state => state.open === 0n && !state.closed,
      update: () => ({ closed: true }) },
  ],
  invariants: {
    "counts-held": state => state.open === count(each([1n, n], i => at(state.held, i))),
    "within-cap": state => state.cap > 0n && state.open <= state.cap && state.cap <= n,
    "closed-empty": state => !state.closed || state.open === 0n,
  },
};

// The fixture of machine.fnl: numbered arrays, ranges and repeated outputs.
const n = 2n;
type Busy = FixedArray<typeof n, boolean>;
type State = { busy: Busy; spent: bigint };
type Input = { type: "assign"; cost: bigint } | { type: "free"; done: Busy };
type Output =
  | { type: "start"; worker: bigint }
  | { type: "stopped"; worker: bigint }
  | { type: "load"; busy: Busy };

function any$q(xs: Busy) {
  return some([1n, n], i => at(xs, i));
}

const dispatch: Machine<State, Input, Output> = {
  name: "dispatch",
  init: () => ({ requires: [], fields: { busy: fill(false), spent: 0n } }),
  actions: [
    {
      input: "assign",
      decide: (state, input) => {
        const slot = first([1n, n], i => !at(state.busy, i), 0n);
        const price = 3n * input.cost + (any$q(state.busy) ? 1n : 0n);
        const total = state.spent + price;
        return !(input.cost > 0n) ? undefined
          : slot === 0n ? { name: "full", update: {} }
          : total > 7n ? { name: "refuse", update: {} }
          : {
              name: "assign",
              update: { busy: put(state.busy, slot, true), spent: max(total, state.spent) },
              emit: [{ type: "start", worker: slot }, { type: "load", busy: put(state.busy, slot, true) }],
            };
      },
    },
    {
      name: "free",
      input: "free",
      guard: (state, input) => any$q(input.done),
      update: (state, input) => ({ busy: each([1n, n], i => at(state.busy, i) && !at(input.done, i)) }),
      emit: (state, input) => repeat([1n, n], i =>
        at(state.busy, i) && at(input.done, i) ? { type: "stopped", worker: i } : undefined),
    },
  ],
  invariants: {
    "spent-in-range": state => state.spent >= 0n && state.spent <= 7n,
    "work-costs": state => !any$q(state.busy) || state.spent >= 3n,
    "busy-costs": state => 3n * count(state.busy) <= max(state.spent, 0n),
  },
};

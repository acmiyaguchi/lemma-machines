// The same policy as counter.hy, with a discriminated input union.
type State = {
  count: bigint;
  limit: bigint;
  mode: "counting" | "stopped";
  note?: string;
};

type Input =
  | { type: "add"; by: bigint }
  | { type: "stop"; why?: string }
  | { type: "reset" };

function room(count: bigint, limit: bigint) {
  return limit - count;
}

const counter: Machine<State, Input> = {
  name: "capped-counter",
  init: (limit: bigint) => ({
    requires: [limit > 0n],
    fields: { count: 0n, limit: limit, mode: "counting" },
  }),
  actions: [
    {
      name: "add-below",
      input: "add",
      guard: (state, input) =>
        state.mode === "counting" && input.by > 0n && input.by < room(state.count, state.limit),
      update: (state, input) => ({ count: state.count + input.by }),
    },
    {
      name: "add-to-limit",
      input: "add",
      guard: (state, input) =>
        state.mode === "counting" && input.by > 0n && input.by >= room(state.count, state.limit),
      update: state => ({ count: state.limit, mode: "stopped", note: "limit" }),
    },
    {
      name: "stop",
      input: "stop",
      guard: state => state.mode === "counting",
      update: (state, input) => ({ mode: "stopped", note: input.why }),
    },
    {
      name: "reset",
      input: "reset",
      guard: state => state.mode === "stopped",
      update: () => ({ count: 0n, mode: "counting", note: undefined }),
    },
  ],
  invariants: {
    "count-in-range": state => state.count >= 0n && state.count <= state.limit,
    "counting-below-limit": state => state.mode === "stopped" || state.count < state.limit,
    "note-only-when-stopped": state => state.note === undefined || state.mode === "stopped",
  },
};

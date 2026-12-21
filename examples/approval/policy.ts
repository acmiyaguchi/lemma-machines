// The policy of policy.fnl, with one type for the names of the tools.
const burst = 2n;
type Tool = "read" | "shell" | "write";
type Call = { id: bigint; tool: Tool };
type State = { allowed: Record<Tool, boolean>; waiting: Queue<Call>; credit: bigint; next: bigint };
type Input =
  | { type: "request"; tool: Tool }
  | { type: "answer"; id: bigint; choice: "once" | "always" | "deny" }
  | { type: "elapsed"; ticks: bigint };
type Output =
  | { type: "run"; call: Call }
  | { type: "ask"; call: Call }
  | { type: "refuse"; id: bigint; reason: "busy" | "denied" };

const approval: Machine<State, Input, Output> = {
  name: "approval",
  init: () => ({
    requires: [],
    fields: { allowed: { read: true, shell: false, write: false }, waiting: [], credit: burst, next: 1n },
  }),
  actions: [
    {
      input: "request",
      // Conditions are tried in order, and each branch is a named action.
      decide: (state, input) => {
        const call = { id: state.next, tool: input.tool };
        const next = state.next + 1n;
        return !at(state.allowed, input.tool)
          ? { name: "hold", update: { next, waiting: push(state.waiting, call) }, emit: [{ type: "ask", call }] }
          : state.credit > 0n
          ? { name: "run", update: { next, credit: state.credit - 1n }, emit: [{ type: "run", call }] }
          : { name: "refuse", update: { next }, emit: [{ type: "refuse", id: call.id, reason: "busy" }] };
      },
    },
    {
      input: "answer",
      decide: (state, input) => {
        const i = find(state.waiting, c => c.id === input.id);
        const call = at(state.waiting, i, { id: 0n, tool: "read" });
        const waiting = remove(state.waiting, i);
        return i === 0n
          ? { name: "late", update: {} }
          : input.choice === "deny"
          ? { name: "deny", update: { waiting }, emit: [{ type: "refuse", id: call.id, reason: "denied" }] }
          : {
              name: "approve",
              update: {
                waiting,
                allowed: put(state.allowed, call.tool,
                  at(state.allowed, call.tool) || input.choice === "always"),
              },
              emit: [{ type: "run", call }],
            };
      },
    },
    {
      name: "refill",
      input: "elapsed",
      guard: (state, input) => input.ticks > 0n,
      update: (state, input) => ({ credit: min(burst, state.credit + 2n * input.ticks) }),
    },
  ],
  invariants: {
    "credit-in-range": state => state.credit >= 0n && state.credit <= burst,
    "reading-stays-allowed": state => at(state.allowed, "read"),
    "ids-are-new": state => 0n === find(state.waiting, c => c.id < 1n || c.id >= state.next),
    "ids-wait-once": state => 0n === find(state.waiting, c => {
      const i = find(state.waiting, d => d.id === c.id);
      return find(remove(state.waiting, i), d => d.id === c.id) > 0n;
    }),
  },
};

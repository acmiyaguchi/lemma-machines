// Agent turn policy. A steered poll forgives prior refusals. A newly
// refused tool call still counts, even on a steered reply.
type State = {
  phase: "request" | "poll" | "refuse" | "execute" | "done" | "failed";
  remaining: bigint;
  "disabled?": boolean;
  refusals: bigint;
  error?: string;
  "cap?"?: boolean;
};

type Input =
  | {
      type: "reply";
      stop: "stop" | "length" | "tool-use" | "aborted" | "error";
      "calls?": boolean;
      "steered?": boolean;
      error?: string;
    }
  | { type: "polled"; "injected?": boolean }
  | { type: "settled" };

// A provider can report length even when there are tool calls to run.
function tools$q(calls$q: boolean, stop: string) {
  return calls$q && stop !== "aborted";
}

function carried(steered$q: boolean, refusals: bigint) {
  return steered$q ? 0n : refusals;
}

const turn: Machine<State, Input> = {
  name: "turn-policy",
  init: (limit: bigint, tool$hchoice?: string) => ({
    requires: [limit > 0n],
    fields: {
      phase: "request", remaining: limit, "disabled?": tool$hchoice === "none", refusals: 0n,
    },
  }),
  actions: [
    {
      name: "reply-error", input: "reply",
      guard: (state, input) => state.phase === "request" && input.stop === "error",
      update: (state, input) => ({ phase: "failed", error: defaultValue(input.error, "unknown") }),
    },
    {
      name: "reply-poll", input: "reply",
      guard: (state, input) => state.phase === "request" && input.stop !== "error"
        && !tools$q(input["calls?"], input.stop),
      update: (state, input) => ({
        phase: "poll", remaining: state.remaining - 1n,
        refusals: carried(input["steered?"], state.refusals),
      }),
    },
    {
      name: "reply-refuse", input: "reply",
      guard: (state, input) => state.phase === "request" && input.stop !== "error"
        && tools$q(input["calls?"], input.stop) && state["disabled?"],
      update: (state, input) => ({
        phase: "refuse", remaining: state.remaining - 1n,
        refusals: carried(input["steered?"], state.refusals) + 1n,
      }),
    },
    {
      name: "reply-execute", input: "reply",
      guard: (state, input) => state.phase === "request" && input.stop !== "error"
        && tools$q(input["calls?"], input.stop) && !state["disabled?"],
      update: (state, input) => ({
        phase: "execute", remaining: state.remaining - 1n,
        refusals: carried(input["steered?"], state.refusals),
      }),
    },
    {
      name: "poll-done", input: "polled",
      guard: (state, input) => state.phase === "poll" && !input["injected?"],
      update: () => ({ phase: "done" }),
    },
    {
      name: "poll-continue", input: "polled",
      guard: (state, input) => state.phase === "poll" && input["injected?"] && state.remaining > 0n,
      update: () => ({ phase: "request", refusals: 0n }),
    },
    {
      name: "poll-cap", input: "polled",
      guard: (state, input) => state.phase === "poll" && input["injected?"] && state.remaining === 0n,
      update: () => ({ phase: "failed", "cap?": true, error: "tool-call loop exceeded safety cap" }),
    },
    {
      name: "refuse-repeated", input: "settled",
      guard: state => state.phase === "refuse" && state.refusals > 1n,
      update: () => ({ phase: "failed", error: "model called tools while tool-choice is none" }),
    },
    {
      name: "refuse-continue", input: "settled",
      guard: state => state.phase === "refuse" && state.refusals <= 1n && state.remaining > 0n,
      update: () => ({ phase: "request" }),
    },
    {
      name: "refuse-cap", input: "settled",
      guard: state => state.phase === "refuse" && state.refusals <= 1n && state.remaining === 0n,
      update: () => ({ phase: "failed", "cap?": true, error: "tool-call loop exceeded safety cap" }),
    },
    {
      name: "execute-continue", input: "settled",
      guard: state => state.phase === "execute" && state.remaining > 0n,
      update: () => ({ phase: "request", refusals: 0n }),
    },
    {
      name: "execute-cap", input: "settled",
      guard: state => state.phase === "execute" && state.remaining === 0n,
      update: () => ({ phase: "failed", "cap?": true, error: "tool-call loop exceeded safety cap" }),
    },
  ],
  invariants: {
    "budget-nonnegative": state => state.remaining >= 0n,
    "request-has-budget": state => state.phase !== "request" || state.remaining >= 1n,
    "refusals-bounded": state => state.refusals >= 0n && state.refusals <= 2n,
    "request-under-two-refusals": state => state.phase !== "request" || state.refusals <= 1n,
    "refusal-needs-disabled-tools": state =>
      state.phase !== "refuse" || (state["disabled?"] && state.refusals >= 1n),
    "failure-has-reason": state => (state.phase === "failed") === (state.error !== undefined),
    "cap-only-on-failure": state => !(state["cap?"] !== undefined) || state.phase === "failed",
  },
};

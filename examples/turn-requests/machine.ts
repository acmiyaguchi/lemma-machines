// The policy of machine.fnl: the turn policy with the requests its host performs.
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
type Output =
  | { type: "poll-input" }
  | { type: "refuse-tools"; count: bigint }
  | { type: "run-tools" }
  | { type: "request-reply"; remaining: bigint }
  | { type: "notify"; message: string }
  | { type: "finish"; error?: string };

// Content decides dispatch even when the provider stopped on length.
function tools$q(calls$q: boolean, stop: string) {
  return calls$q && stop !== "aborted";
}
// Steering forgives earlier refusals.
function carried(steered$q: boolean, refusals: bigint) {
  return steered$q ? 0n : refusals;
}

const requests: Machine<State, Input, Output> = {
  name: "turn-requests",
  init: (limit: bigint, tool$hchoice?: string) => ({
    requires: [limit > 0n],
    fields: { phase: "request", remaining: limit, "disabled?": tool$hchoice === "none", refusals: 0n },
  }),
  actions: [
    {
      input: "reply",
      decide: (state, input) => {
        const left = state.remaining - 1n;
        const refusals = carried(input["steered?"], state.refusals);
        const reason = defaultValue(input.error, "unknown");
        return state.phase !== "request"
          ? undefined
          : input.stop === "error"
          ? {
              name: "reply-error",
              update: { phase: "failed", error: reason },
              emit: [{ type: "notify", message: reason }, { type: "finish", error: reason }],
            }
          : !tools$q(input["calls?"], input.stop)
          ? { name: "reply-poll", update: { phase: "poll", remaining: left, refusals }, emit: [{ type: "poll-input" }] }
          : state["disabled?"]
          ? {
              name: "reply-refuse",
              update: { phase: "refuse", remaining: left, refusals: refusals + 1n },
              emit: [{ type: "refuse-tools", count: refusals + 1n }],
            }
          : { name: "reply-execute", update: { phase: "execute", remaining: left, refusals }, emit: [{ type: "run-tools" }] };
      },
    },
    // Independent guards here, so the determinism check still covers overlap.
    {
      input: "polled",
      decide: (state, input) => state.phase === "poll" ? [
        { name: "poll-done", guard: !input["injected?"], update: { phase: "done" }, emit: [{ type: "finish" }] },
        {
          name: "poll-continue",
          guard: input["injected?"] && state.remaining > 0n,
          update: { phase: "request", refusals: 0n },
          emit: [{ type: "request-reply", remaining: state.remaining }],
        },
        {
          name: "poll-cap",
          guard: input["injected?"] && state.remaining === 0n,
          update: { phase: "failed", "cap?": true, error: "tool-call loop exceeded safety cap" },
          emit: [
            { type: "notify", message: "tool-call loop exceeded safety cap" },
            { type: "finish", error: "tool-call loop exceeded safety cap" },
          ],
        },
      ] : undefined,
    },
    {
      input: "settled",
      decide: state => state.phase === "refuse" ? [
        {
          name: "refuse-repeated",
          guard: state.refusals > 1n,
          update: { phase: "failed", error: "model called tools while tool-choice is none" },
          emit: [
            { type: "notify", message: "model called tools while tool-choice is none" },
            { type: "finish", error: "model called tools while tool-choice is none" },
          ],
        },
        {
          name: "refuse-continue",
          guard: state.refusals <= 1n && state.remaining > 0n,
          update: { phase: "request" },
          emit: [{ type: "request-reply", remaining: state.remaining }],
        },
        {
          name: "refuse-cap",
          guard: state.refusals <= 1n && state.remaining === 0n,
          update: { phase: "failed", "cap?": true, error: "tool-call loop exceeded safety cap" },
          emit: [
            { type: "notify", message: "tool-call loop exceeded safety cap" },
            { type: "finish", error: "tool-call loop exceeded safety cap" },
          ],
        },
      ] : undefined,
    },
    {
      input: "settled",
      decide: state => state.phase === "execute" ? [
        {
          name: "execute-continue",
          guard: state.remaining > 0n,
          update: { phase: "request", refusals: 0n },
          emit: [{ type: "request-reply", remaining: state.remaining }],
        },
        {
          name: "execute-cap",
          guard: state.remaining === 0n,
          update: { phase: "failed", "cap?": true, error: "tool-call loop exceeded safety cap" },
          emit: [
            { type: "notify", message: "tool-call loop exceeded safety cap" },
            { type: "finish", error: "tool-call loop exceeded safety cap" },
          ],
        },
      ] : undefined,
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

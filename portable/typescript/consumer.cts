// An external application can import the policy without the builder or model.
import { initial, enabled, step, stepWithAction, type State, type Input, type Action } from "./turn.cjs";

function check(value: boolean, message: string) {
  if (!value) throw new Error(message);
}

function expectState(actual: State, expected: State) {
  const fields = Object.keys(expected) as (keyof State)[];
  check(Object.keys(actual).length === fields.length, "unexpected state fields");
  for (const field of fields) check(actual[field] === expected[field], "wrong " + field);
}

function advance(pre: State, input: Input, expected: Action, successor: State): State {
  const names = enabled(pre, input);
  check(names.length === 1 && names[0] === expected, "wrong enabled actions");
  const [post, selected] = stepWithAction(pre, input);
  check(selected === expected && post !== pre, "wrong step");
  expectState(post, successor);
  return post;
}

function fails(kind: string, op: () => unknown) {
  try {
    op();
  } catch (error) {
    if (error instanceof Error && "kind" in error && error.kind === kind) return;
    throw error;
  }
  throw new Error("expected " + kind);
}

const start = initial(2n, "none");
expectState(start, { phase: "request", remaining: 2n, "disabled?": true, refusals: 0n });
const refused = advance(start, { type: "reply", stop: "tool-use", "calls?": true, "steered?": false },
  "reply-refuse", { phase: "refuse", remaining: 1n, "disabled?": true, refusals: 1n });
const retry = advance(refused, { type: "settled" },
  "refuse-continue", { phase: "request", remaining: 1n, "disabled?": true, refusals: 1n });
const poll = advance(retry, { type: "reply", stop: "stop", "calls?": false, "steered?": true },
  "reply-poll", { phase: "poll", remaining: 0n, "disabled?": true, refusals: 0n });
const done = advance(poll, { type: "polled", "injected?": false },
  "poll-done", { phase: "done", remaining: 0n, "disabled?": true, refusals: 0n });

check(enabled(done, { type: "settled" }).length === 0, "terminal state accepted work");
fails("disabled", () => step(done, { type: "settled" }));
// Simulate bad data crossing a boundary that TypeScript cannot check.
const received: unknown = { type: "polled", "injected?": 0 };
fails("malformed", () => step(poll, received as Input));

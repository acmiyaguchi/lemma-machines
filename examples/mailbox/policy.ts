// The policy of policy.fnl: who holds a session and what waits for it.
type Job = { id: bigint; key?: bigint };
type Lines = "steering" | "follow-up";
type Mode = "one-at-a-time" | "all";
type State = {
  kind: "none" | "turn" | "exclusive";
  n: bigint;
  hid: bigint;
  job?: bigint;
  "cancel?": boolean;
  steering: Queue<bigint>;
  "follow-up": Queue<bigint>;
  "start?": boolean;
  "first-up"?: bigint;
  jobs: Queue<Job>;
  "next-job": bigint;
  "next-seq": bigint;
  mode: Record<Lines, Mode>;
};
type Input =
  | { type: "offer"; turn?: bigint; "follow-up?": boolean; "start-now?": boolean }
  | { type: "take"; queue: Lines }
  | { type: "release"; hid?: bigint }
  | { type: "spawn-failed"; hid?: bigint }
  | { type: "cancel"; hid?: bigint }
  | { type: "clear"; lines: Lines | "both" }
  | { type: "set-mode"; queue: Lines; mode: Mode }
  | { type: "request-job"; key?: bigint; "start-now?": boolean }
  | { type: "next-job" }
  | { type: "detach" };
type Output =
  | { type: "admitted"; seq: bigint; queue: Lines; "start?": boolean; "consumed?": boolean }
  | { type: "refused"; seq: bigint; reason: "busy" | "stale" }
  | { type: "started"; seq: bigint; turn: bigint; hid: bigint }
  | { type: "job-started"; job: bigint; hid: bigint }
  | { type: "requested"; job: bigint; "merged?": boolean }
  | { type: "released"; "ended-turn"?: bigint; hid: bigint; items: Queue<bigint>; cause: "exit" | "spawn-failed" }
  | { type: "taken"; queue: Lines; turn: bigint; items: Queue<bigint> }
  | { type: "cancelled"; "accepted?": boolean; hid: bigint }
  | { type: "cleared"; turn: bigint; steering: Queue<bigint>; "follow-up": Queue<bigint> };

// The line whose offer asked for a turn starts first, else the oldest.
function start$hindex(q: Queue<bigint>, first$hup?: bigint) {
  return max(1n, find(q, seq => first$hup === seq));
}
function rest$hof(q: Queue<bigint>, mode: string) {
  return mode === "all" ? [] : remove(q, 1n);
}
function taken$hof(q: Queue<bigint>, mode: string) {
  return mode === "all" || length(q) === 0n ? q : push([], defaultValue(at(q, 1n), 0n));
}

const mailbox: Machine<State, Input, Output> = {
  name: "mailbox",
  init: () => ({
    requires: [],
    fields: {
      kind: "none", n: 0n, hid: 0n, "cancel?": false, steering: [], "follow-up": [], "start?": false,
      jobs: [], "next-job": 1n, "next-seq": 1n, mode: fill("one-at-a-time"),
    },
  }),
  actions: [
    {
      input: "offer",
      decide: (state, input) => {
        const target = defaultValue(input.turn, -1n);
        const turn$q = state.kind === "turn";
        const named$q = !input["follow-up?"] && target >= 0n;
        const stale$q = named$q && target > 0n && !(turn$q && target === state.n);
        const busy$q = named$q && target === 0n && state.kind !== "none";
        const admit$q = !(stale$q || busy$q);
        const steer$q = admit$q && turn$q && !input["follow-up?"];
        const queue$q = admit$q && !steer$q;
        const asks$q = queue$q && !input["follow-up?"];
        const seq = state["next-seq"];
        const waiting = queue$q ? push(state["follow-up"], seq) : state["follow-up"];
        const start$q = state["start?"] || asks$q;
        const first$hup = asks$q && !(state["first-up"] !== undefined) ? seq : state["first-up"];
        const starts$q = input["start-now?"] && state.kind === "none" && start$q && length(waiting) > 0n;
        const index = start$hindex(waiting, first$hup);
        const line = defaultValue(at(waiting, index), 0n);
        return {
          name: "offer",
          update: {
            "next-seq": seq + 1n,
            steering: steer$q ? push(state.steering, seq) : state.steering,
            "follow-up": starts$q ? remove(waiting, index) : waiting,
            "start?": start$q && !starts$q,
            "first-up": starts$q ? undefined : first$hup,
            kind: starts$q ? "turn" : state.kind,
            n: starts$q ? state.n + 1n : state.n,
            hid: starts$q ? state.hid + 1n : state.hid,
            "cancel?": state["cancel?"] && !starts$q,
          },
          emit: [
            stale$q ? { type: "refused", seq, reason: "stale" } : undefined,
            busy$q ? { type: "refused", seq, reason: "busy" } : undefined,
            steer$q ? { type: "admitted", seq, queue: "steering", "start?": false, "consumed?": false } : undefined,
            queue$q
              ? { type: "admitted", seq, queue: "follow-up", "start?": asks$q, "consumed?": starts$q && line === seq }
              : undefined,
            starts$q ? { type: "started", seq: line, turn: state.n + 1n, hid: state.hid + 1n } : undefined,
          ],
        };
      },
    },
    // A pending turn goes before any waiting job.
    {
      input: "next-job",
      decide: state => {
        const idle$q = state.kind === "none";
        const index = start$hindex(state["follow-up"], state["first-up"]);
        const job = at(state.jobs, 1n, { id: 0n });
        return idle$q && state["start?"] && length(state["follow-up"]) > 0n
          ? {
              name: "start-turn",
              update: {
                "follow-up": remove(state["follow-up"], index), "start?": false, "first-up": undefined,
                kind: "turn", n: state.n + 1n, hid: state.hid + 1n, "cancel?": false,
              },
              emit: [{
                type: "started", seq: defaultValue(at(state["follow-up"], index), 0n),
                turn: state.n + 1n, hid: state.hid + 1n,
              }],
            }
          : idle$q && length(state.jobs) > 0n
          ? {
              name: "start-job",
              update: {
                jobs: remove(state.jobs, 1n), kind: "exclusive", job: job.id, hid: state.hid + 1n, "cancel?": false,
              },
              emit: [{ type: "job-started", job: job.id, hid: state.hid + 1n }],
            }
          : { name: "wait", update: {} };
      },
    },
    // A request with the key of a waiting job stands for that job.
    {
      input: "request-job",
      decide: (state, input) => {
        const same = find(state.jobs, j => input.key !== undefined && j.key === input.key);
        const old = at(state.jobs, same, { id: state["next-job"] });
        const jobs = same === 0n ? push(state.jobs, { id: state["next-job"], key: input.key }) : state.jobs;
        const head = at(jobs, 1n, { id: 0n });
        const pending$q = state["start?"] && length(state["follow-up"]) > 0n;
        const starts$q = input["start-now?"] && state.kind === "none" && !pending$q;
        return {
          name: "request-job",
          update: {
            "next-job": same === 0n ? state["next-job"] + 1n : state["next-job"],
            jobs: starts$q ? remove(jobs, 1n) : jobs,
            kind: starts$q ? "exclusive" : state.kind,
            job: starts$q ? head.id : state.job,
            hid: starts$q ? state.hid + 1n : state.hid,
            "cancel?": state["cancel?"] && !starts$q,
          },
          emit: [
            { type: "requested", job: old.id, "merged?": same > 0n },
            starts$q ? { type: "job-started", job: head.id, hid: state.hid + 1n } : undefined,
          ],
        };
      },
    },
    // Only the current holder's number counts, so a late report does nothing.
    {
      input: "release",
      decide: (state, input) => {
        const current$q = state.kind !== "none" && input.hid === state.hid;
        return current$q
          ? {
              name: "release",
              update: { kind: "none", job: undefined, "cancel?": false, steering: [] },
              emit: [{
                type: "released", "ended-turn": state.kind === "turn" ? state.n : undefined,
                hid: state.hid, items: state.steering, cause: "exit",
              }],
            }
          : { name: "stale-release", update: {} };
      },
    },
    {
      input: "spawn-failed",
      decide: (state, input) => {
        const current$q = state.kind !== "none" && input.hid === state.hid;
        return current$q
          ? {
              name: "spawn-failed",
              update: { kind: "none", job: undefined, "cancel?": false, steering: [] },
              emit: [{
                type: "released", "ended-turn": state.kind === "turn" ? state.n : undefined,
                hid: state.hid, items: state.steering, cause: "spawn-failed",
              }],
            }
          : { name: "stale-spawn-failed", update: {} };
      },
    },
    {
      input: "take",
      decide: (state, input) => {
        const mode = at(state.mode, input.queue);
        const allowed$q = state.kind === "turn" && (input.queue === "steering" || length(state.steering) === 0n);
        return {
          name: "take",
          update: {
            steering: allowed$q && input.queue === "steering" ? rest$hof(state.steering, mode) : state.steering,
            "follow-up": allowed$q && input.queue === "follow-up"
              ? rest$hof(state["follow-up"], mode) : state["follow-up"],
          },
          emit: [{
            type: "taken", queue: input.queue, turn: state.n,
            items: !allowed$q ? []
              : taken$hof(input.queue === "steering" ? state.steering : state["follow-up"], mode),
          }],
        };
      },
    },
    {
      input: "cancel",
      decide: (state, input) => {
        const current$q = state.kind !== "none" && input.hid === state.hid;
        return {
          name: "cancel",
          update: { "cancel?": state["cancel?"] || current$q },
          emit: [{ type: "cancelled", "accepted?": current$q, hid: state.hid }],
        };
      },
    },
    {
      input: "clear",
      decide: (state, input) => {
        const steering$q = input.lines !== "follow-up";
        const follow$hup$q = input.lines !== "steering";
        return {
          name: "clear",
          update: {
            steering: steering$q ? [] : state.steering,
            "follow-up": follow$hup$q ? [] : state["follow-up"],
            "start?": state["start?"] && !follow$hup$q,
            "first-up": follow$hup$q ? undefined : state["first-up"],
          },
          emit: [{
            type: "cleared", turn: state.n, steering: steering$q ? state.steering : [],
            "follow-up": follow$hup$q ? state["follow-up"] : [],
          }],
        };
      },
    },
    {
      name: "set-mode",
      input: "set-mode",
      guard: () => true,
      update: (state, input) => ({ mode: put(state.mode, input.queue, input.mode) }),
    },
    { name: "detach", input: "detach", guard: () => true, update: () => ({ "start?": false, "first-up": undefined }) },
  ],
  invariants: {
    "steering-needs-a-turn": state => state.kind === "turn" || length(state.steering) === 0n,
    "only-a-holder-is-cancelled": state => !state["cancel?"] || state.kind !== "none",
    "a-pending-start-has-its-line": state =>
      !state["start?"] || find(state["follow-up"], seq => state["first-up"] === seq) > 0n,
    "lines-wait-once": state =>
      0n === find(state["follow-up"], seq => seq >= state["next-seq"]) &&
      0n === find(state.steering, seq =>
        seq >= state["next-seq"] || find(state["follow-up"], other => other === seq) > 0n),
    "job-keys-are-unique": state => 0n === find(state.jobs, j => {
      const i = find(state.jobs, k => k.key === j.key);
      const first = at(state.jobs, i);
      return j.key !== undefined && j.id !== defaultValue(first.id, 0n);
    }),
  },
};

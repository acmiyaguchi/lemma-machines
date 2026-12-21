// The fixture of machine.fnl: records, queues and values indexed by name.
type Place = "local" | "remote";
type Line = { seq: bigint; note?: bigint };
type State = {
  waiting: Queue<Line>;
  recent: Queue<bigint>;
  last: Line;
  next: bigint;
  open: Record<Place, boolean>;
};
type Input =
  | { type: "offer"; from: Place; note?: bigint }
  | { type: "take"; seq: bigint }
  | { type: "switch"; from: Place };
type Output = { type: "taken"; line: Line; left: Queue<Line> } | { type: "refused"; from: Place };

function waits$q(q: Queue<Line>, seq: bigint) {
  return find(q, x => x.seq === seq) > 0n;
}

const queues: Machine<State, Input, Output> = {
  name: "queues",
  init: () => ({
    requires: [],
    fields: { waiting: [], recent: [], last: { seq: 0n }, next: 1n, open: { local: true, remote: false } },
  }),
  actions: [
    {
      input: "offer",
      decide: (state, input) => state.next < 4n
        ? !at(state.open, input.from) || length(state.waiting) >= 2n
          ? { name: "refuse", update: {}, emit: [{ type: "refused", from: input.from }] }
          : {
              name: "offer",
              update: { waiting: push(state.waiting, { seq: state.next, note: input.note }), next: state.next + 1n },
            }
        : undefined,
    },
    {
      input: "take",
      decide: (state, input) => {
        const i = find(state.waiting, x => x.seq === input.seq);
        const line = at(state.waiting, i, { seq: 0n });
        const left = remove(state.waiting, i);
        return i === 0n
          ? { name: "missing", update: {} }
          : {
              name: "take",
              update: { waiting: left, last: line, recent: push(remove(state.recent, 1n), line.seq) },
              emit: [{ type: "taken", line, left }],
            };
      },
    },
    {
      name: "switch",
      input: "switch",
      guard: () => true,
      update: (state, input) => ({ open: put(state.open, input.from, !at(state.open, input.from)) }),
    },
  ],
  invariants: {
    "in-order": state => 0n === find(state.waiting, x => {
      const head = at(state.waiting, 1n);
      return x.seq >= state.next || x.seq < defaultValue(head.seq, 0n);
    }),
    "taken-lines-leave": state =>
      0n === find(state.recent, seq => seq >= state.next || waits$q(state.waiting, seq)),
    "no-duplicates": state => 0n === find(state.waiting, x => {
      const i = find(state.waiting, y => y.seq === x.seq);
      return find(remove(state.waiting, i), y => y.seq === x.seq) > 0n;
    }),
    "last-is-recent": state => state.last.seq === defaultValue(at(state.recent, 1n), 0n),
  },
};

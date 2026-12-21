// Distinguish ordering, optional presence and checked arithmetic at the boundary.
type State = { a: bigint; b: bigint; flag?: boolean; ready: boolean; text: string };
type Input =
  | { type: "choose" }
  | { type: "mark"; flag?: boolean }
  | { type: "up" }
  | { type: "down" }
  | { type: "fallback"; v?: bigint }
  | { type: "lazy" }
  | { type: "classify"; keep: boolean }
  | { type: "late" }
  | { type: "strict" }
  | { type: "skip" };

function one() { return 1n; }
function ignore(x: bigint) { return 0n; }

const probe: Machine<State, Input> = {
  name: "probe",
  init: () => ({ requires: [], fields: { a: 0n, b: 1n, ready: true, text: "" } }),
  actions: [
    {
      name: "first", input: "choose",
      guard: state => state.ready && (state.text === "" || state.a === 0n),
      update: state => ({ a: state.b, b: state.a }),
    },
    {
      name: "second", input: "choose",
      guard: state => state.ready,
      update: state => ({ a: state.b, b: state.a }),
    },
    {
      name: "mark", input: "mark", guard: () => true,
      update: (state, input) => ({ flag: input.flag, ready: defaultValue(input.flag, true) }),
    },
    {
      name: "up", input: "up", guard: () => true,
      update: state => ({ a: (state.a + one()) - 1n }),
    },
    {
      name: "down", input: "down", guard: () => true,
      update: state => ({ a: (state.a - 1n) + 1n }),
    },
    {
      name: "eager", input: "fallback", guard: () => true,
      update: (state, input) => ({ a: defaultValue(input.v, state.a + 1n) }),
    },
    {
      name: "lazy", input: "lazy",
      guard: state => state.ready || state.a + 1n > 0n,
      update: state => ({ a: state.ready ? 0n : state.a + 1n }),
    },
    {
      name: "classify", input: "classify", guard: () => true,
      update: (state, input) => ({
        flag: input.keep ? false : undefined,
        text: input.keep ? "yes" : "no",
        ready: state.flag !== undefined,
      }),
    },
    { name: "earlier", input: "late", guard: () => true, update: () => ({}) },
    { name: "later", input: "late", guard: state => state.a + 1n > 0n, update: () => ({}) },
    {
      name: "strict", input: "strict", guard: () => true,
      update: state => ({ a: ignore(state.a + 1n) }),
    },
    {
      name: "skip", input: "skip",
      guard: state => !state.ready && state.a + 1n > 0n,
      update: () => ({}),
    },
  ],
  invariants: {},
};

// One input per column. A step places the next row's queen in that column.
const n = 4n;
type State = { row: bigint; q: FixedArray<typeof n, bigint> };
type Input = { type: "col-1" } | { type: "col-2" } | { type: "col-3" } | { type: "col-4" };

const queens: Machine<State, Input> = {
  name: "queens",
  init: () => ({ requires: [], fields: { row: 0n, q: fill(0n) } }),
  actions: repeat([1n, n], c => ({
    name: `place-${c}`,
    input: `col-${c}` as "col-1", // any input of this shape
    guard: (state: State) => state.row < n && every([1n, n], p => {
      const taken = at(state.q, p);
      const apart = state.row + 1n - p;
      return p > state.row || taken !== c && taken !== c + apart && taken !== c - apart;
    }),
    update: (state: State) => ({ row: state.row + 1n, q: put(state.q, state.row + 1n, c) }),
  })),
  invariants: {},
};

// Contextual types for the counter experiment. The declaration is never executed.
type Machine<S, I extends { type: string }> = {
  name: string;
  init: (...args: never[]) => { requires: boolean[]; fields: S };
  actions: {
    [K in I["type"]]: {
      name: string;
      input: K;
      guard: (state: S, input: Extract<I, { type: K }>) => boolean;
      update: (state: S, input: Extract<I, { type: K }>) => Partial<S>;
    };
  }[I["type"]][];
  invariants: Record<string, (state: S) => boolean>;
};

// The library a declaration may use. It gives types only: the source is read,
// never executed. See README.md for the meaning of each name.

// An ordered list with no limit at run time.
interface Queue<T> extends ReadonlyArray<T> {}
// N values numbered from 1n. Use Record<"a" | "b", T> for values indexed by name.
interface FixedArray<N extends bigint, T> { readonly size: N; readonly item: T }
type Range = [low: bigint, high: bigint];
type Item<T> = T extends object ? { [K in keyof T]?: T[K] } : T | undefined;

declare function defaultValue<T>(option: T | undefined, fallback: T): T;
declare function min(a: bigint, b: bigint, ...more: bigint[]): bigint;
declare function max(a: bigint, b: bigint, ...more: bigint[]): bigint;

declare function push<T>(queue: readonly [], item: T): Queue<T>;
declare function push<T>(queue: Queue<T>, item: NoInfer<T>): Queue<T>;
declare function remove<T>(queue: Queue<T>, index: bigint): Queue<T>;
declare function length(queue: Queue<unknown>): bigint;
// The index of the first match, or 0n.
declare function find<T>(queue: Queue<T>, test: (item: T) => boolean): bigint;

declare function at<T>(queue: Queue<T>, index: bigint): Item<T>;
declare function at<T>(queue: Queue<T>, index: bigint, fallback: NoInfer<T>): T;
declare function at<T>(array: FixedArray<bigint, T>, index: bigint, fallback?: NoInfer<T>): T;
declare function at<K extends string, T>(array: Record<K, T>, name: NoInfer<K>): T;
declare function at<K extends string, T>(array: Record<K, T>, name: string, fallback: NoInfer<T>): T;
declare function put<N extends bigint, T>(array: FixedArray<N, T>, index: bigint, value: NoInfer<T>): FixedArray<N, T>;
declare function put<K extends string, T>(array: Record<K, T>, name: string, value: NoInfer<T>): Record<K, T>;
declare function count(array: FixedArray<bigint, boolean> | Record<string, boolean>): bigint;
// The same value for every element.
declare function fill(value: unknown): never;

declare function each<T>(range: Range, value: (index: bigint) => T, where?: (index: bigint) => boolean): FixedArray<any, T>;
declare function every(range: Range, test: (index: bigint) => boolean, where?: (index: bigint) => boolean): boolean;
declare function some(range: Range, test: (index: bigint) => boolean, where?: (index: bigint) => boolean): boolean;
declare function first(range: Range, test: (index: bigint) => boolean, fallback: bigint, where?: (index: bigint) => boolean): bigint;
// Copies of rules, actions or outputs, one for each index.
// Annotate the state parameter in a rule whose input name is generated.
declare function repeat<T>(range: Range, body: (index: bigint) => T, where?: (index: bigint) => boolean): T;

type Many<T> = T | undefined | Many<T>[];
type Tagged = { type: string };

type Decision<S, O> = Many<{ name: string; guard?: boolean; update: Partial<S>; emit?: Many<O> }>;
type Rule<S, I extends Tagged, O, U = S> = {
  [K in I["type"]]:
    | {
        name: string;
        input: K;
        guard: (state: S, input: Extract<I, { type: K }>) => boolean;
        update: (state: S, input: Extract<I, { type: K }>) => Partial<U>;
        emit?: (state: S, input: Extract<I, { type: K }>) => Many<O>;
      }
    | { input: K; decide: (state: S, input: Extract<I, { type: K }>) => Decision<U, O> };
}[I["type"]];

type Machine<S, I extends Tagged, O = never> = {
  name: string;
  init: (...args: never[]) => { requires: boolean[]; fields: S };
  actions: Many<Rule<S, I, O>>;
  invariants: Record<string, (state: S) => boolean>;
};

// State, promises and laws that exist only while checking. C holds the fields
// and E the events that are not calls to the machine.
type About<S, I extends Tagged, Key extends string, Result> = {
  [K in I["type"]]: { input: K } & { [P in Key]: (state: S, input: Extract<I, { type: K }>) => Result };
}[I["type"]];

type Checking<S, I extends Tagged, C = {}, E extends Tagged = never> = {
  init?: (...args: never[]) => { requires: boolean[]; fields: C };
  assume?: Many<About<S & C, I, "holds", boolean>>;
  track?: Many<About<S & C, I, "update", Partial<C>>>;
  actions?: Many<Rule<S & C, E, never, C>>;
  invariants?: Record<string, (state: S & C) => boolean>;
};

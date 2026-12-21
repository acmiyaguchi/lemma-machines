// Compile checked expressions and dispatch to JavaScript closures.
// This file and the normalized data form a standalone CommonJS module.
"use strict";

class Failure extends Error {
  constructor(kind, detail = "") {
    super(detail ? `${kind}: ${detail}` : kind);
    this.kind = kind;
  }
}

function fits64(value) {
  return typeof value === "bigint" && BigInt.asIntN(64, value) === value;
}

function checked(value) {
  if (!fits64(value)) throw new Failure("evaluation", "integer overflow");
  return value;
}

function accepts(t, value) {
  switch (t.kind) {
    case "int": return fits64(value);
    case "bool": return typeof value === "boolean";
    case "str": return typeof value === "string" && value.isWellFormed();
    case "enum": return t.values.includes(value);
    case "option": return value === undefined || accepts(t.of, value);
    case "queue": return Array.isArray(value) && Array.from(value).every(x => accepts(t.of, x));
    case "record": return plain(value) && Reflect.ownKeys(value).every(k => t.fields.some(f => f.name === k))
      && t.fields.every(f => accepts(f.type, Object.hasOwn(value, f.name) ? value[f.name] : undefined));
    default: throw Error(`unsupported type ${t.kind}`);
  }
}

function plain(row) {
  return row !== null && typeof row === "object" && Object.getPrototypeOf(row) === Object.prototype;
}

function validate(fields, row, tagged = false) {
  if (!plain(row))
    throw new Failure("malformed");
  for (const key of Reflect.ownKeys(row)) {
    if (!(tagged && key === "type") && !fields.some(f => f.name === key))
      throw new Failure("malformed", String(key));
  }
  for (const f of fields) {
    if (!accepts(f.type, Object.hasOwn(row, f.name) ? row[f.name] : undefined))
      throw new Failure("malformed", f.name);
  }
}

const within = (queue, i) => i >= 1n && i <= BigInt(queue.length);
const present = entries => Object.fromEntries(entries.filter(([, value]) => value !== undefined));

function compile(m) {
  const helpers = new Map();
  const inputs = new Map(m.inputs.map(i => [i.kind, i.fields]));

  // env holds state, input, args for the current helper and item for a find.
  function expression(e, params = [], own) {
    switch (e.op) {
      case "lit": return () => e.value;
      case "none": return () => undefined;
      case "some": return expression(e.arg, params, own);
      case "queue": return () => [];
      case "var": {
        if (e.name === own) return env => env.item;
        if (own && e.name.startsWith(own + ".")) {
          const field = e.name.slice(own.length + 1);
          return env => Object.hasOwn(env.item, field) ? env.item[field] : undefined;
        }
        const index = params.findIndex(p => p.name === e.name);
        return env => env.args[index];
      }
      case "state": case "input":
        return env => Object.hasOwn(env[e.op], e.field) ? env[e.op][e.field] : undefined;
    }
    const args = e.args.map(a => expression(a, params, own));
    const [a, b] = args;
    switch (e.op) {
      case "call": {
        const body = helpers.get(e.name);
        return env => body({ args: args.map(f => f(env)) });
      }
      case "and": return env => args.every(f => f(env));
      case "or": return env => args.some(f => f(env));
      case "not": return env => !a(env);
      case "some?": return env => a(env) !== undefined;
      case "default": return env => {
        const value = a(env);
        const fallback = b(env);
        return value === undefined ? fallback : value;
      };
      case "if": return env => {
        for (let i = 0; i < args.length - 1; i += 2) {
          if (args[i](env)) return args[i + 1](env);
        }
        return args.at(-1)(env);
      };
      case "=": return env => a(env) === b(env);
      case "not=": return env => a(env) !== b(env);
      case "<": return env => a(env) < b(env);
      case ">": return env => a(env) > b(env);
      case "<=": return env => a(env) <= b(env);
      case ">=": return env => a(env) >= b(env);
      case "+": return env => checked(a(env) + b(env));
      case "-": return env => checked(a(env) - b(env));
      case "length": return env => BigInt(a(env).length);
      case "push": {
        const { of } = e.type;
        const item = of.kind !== "record" ? args[1] : env =>
          present(of.fields.map((f, i) => [f.name, args[i + 1](env)]));
        return env => [...a(env), item(env)];
      }
      case "remove": return env => {
        const queue = a(env), i = b(env);
        return within(queue, i) ? queue.toSpliced(Number(i) - 1, 1) : queue;
      };
      case "item": return env => {
        const queue = a(env), i = b(env);
        if (!within(queue, i)) return undefined;
        const item = queue[Number(i) - 1];
        return e.field === undefined ? item : Object.hasOwn(item, e.field) ? item[e.field] : undefined;
      };
      case "find": {
        const test = expression(e.body, e.params, e.item);
        return env => {
          const [queue, ...captured] = args.map(f => f(env));
          return BigInt(queue.findIndex(item => test({ args: captured, item })) + 1);
        };
      }
      default: throw Error(`unsupported expression ${e.op}`);
    }
  }
  for (const h of m.helpers) helpers.set(h.name, expression(h.body, h.params));

  function updates(entries, params) {
    const assignments = new Map(entries.map(u => [u.field, expression(u.value, params)]));
    return env => {
      const result = [];
      for (const { name } of m.state) {
        const assign = assignments.get(name);
        const value = assign ? assign(env)
          : env.state && Object.hasOwn(env.state, name) ? env.state[name] : undefined;
        if (value !== undefined) result.push([name, value]);
      }
      return Object.fromEntries(result);
    };
  }

  const requires = m.init.requires.map(e => expression(e, m.params));
  const initialize = updates(m.init.fields, m.params);
  function initial(...args) {
    if (args.length > m.params.length || !m.params.every((p, i) => accepts(p.type, args[i])))
      throw new Failure("malformed");
    const index = requires.findIndex(test => !test({ args }));
    if (index >= 0) throw new Failure("requirement", index + 1);
    return initialize({ args });
  }

  const actions = m.actions.map(a => ({
    name: a.name, input: a.input, guard: expression(a.guard), update: updates(a.update),
    emit: a.emit?.map(x => ({
      kind: x.kind, when: x.when && expression(x.when),
      fields: x.fields.map(f => [f.field, expression(f.value)]),
    })),
  }));
  function outputs(emit, env) {
    return emit.filter(x => !x.when || x.when(env)).map(x =>
      ({ type: x.kind, ...present(x.fields.map(([name, value]) => [name, value(env)])) }));
  }
  function* matching(state, input) {
    validate(m.state, state);
    if (!input || !Object.hasOwn(input, "type") || !inputs.has(input.type))
      throw new Failure("malformed");
    validate(inputs.get(input.type), input, true);
    for (const a of actions) {
      if (a.input === input.type && a.guard({ state, input })) yield a;
    }
  }
  function enabled(state, input) {
    return Array.from(matching(state, input), a => a.name);
  }
  function stepWithAction(state, input) {
    for (const a of matching(state, input)) {
      const env = { state, input };
      const result = [a.update(env), a.name];
      return a.emit ? [...result, outputs(a.emit, env)] : result;
    }
    throw new Failure("disabled");
  }
  function step(state, input) {
    const [result, , emitted] = stepWithAction(state, input);
    return emitted ? [result, emitted] : result;
  }
  return { initial, enabled, step, stepWithAction };
}

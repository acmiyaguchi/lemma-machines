// Replay queries with only the validated field declarations and a built module.
// Expected outcomes never cross the process boundary.
"use strict";
const assert = require("node:assert/strict");
const fs = require("node:fs");
const api = require(process.argv[2]);
const { params, state, inputs, queries } = JSON.parse(fs.readFileSync(0, "utf8"), (_, value, context) =>
  typeof value === "number" ? BigInt(context.source) : value);
const variants = new Map(inputs.map(i => [i.kind, i.fields]));

function malformed() {
  throw Object.assign(new Error("invalid slots"), { kind: "malformed" });
}

function unpack(fields, slots) {
  if (!Array.isArray(slots) || slots.length !== fields.length) malformed();
  return fields.map((f, i) => {
    const slot = slots[i];
    if (f.type.kind !== "option") return slot;
    if (!Array.isArray(slot) || slot.length > 1) malformed();
    return slot[0];
  });
}

function record(fields, slots) {
  const values = unpack(fields, slots);
  return Object.fromEntries(fields.map((f, i) => [f.name, values[i]]).filter(([, v]) => v !== undefined));
}

function pack(row) {
  assert.ok(Object.keys(row).every(k => state.some(f => f.name === k)), "undeclared successor field");
  return state.map(f => {
    const present = Object.hasOwn(row, f.name);
    if (f.type.kind === "option") return present ? [row[f.name]] : [];
    assert.ok(present, "missing successor field " + f.name);
    return row[f.name];
  });
}

function observe(query) {
  const event = {};
  try {
    let post;
    if (query.init) {
      post = api.initial(...unpack(params, query.init));
    } else {
      const pre = Object.freeze(record(state, query.pre));
      const input = Object.freeze({ type: query.input, ...record(variants.get(query.input) ?? [], query.args) });
      try {
        event.enabled = api.enabled(pre, input);
      } catch (error) {
        // A later guard can fail even when the first matching step succeeds.
        if (error.kind !== "evaluation" && error.kind !== "malformed") throw error;
      }
      try {
        [post, event.action] = api.stepWithAction(pre, input);
      } catch (error) {
        if (error.kind) assert.throws(() => api.step(pre, input), { kind: error.kind });
        throw error;
      }
      const plain = api.step(pre, input);
      assert.deepEqual(plain, post);
      assert.notEqual(plain, post, "reused successor");
      for (const row of [plain, post]) {
        assert.notEqual(row, pre, "aliased state");
        assert.notEqual(row, input, "aliased input");
      }
    }
    event.post = pack(post);
  } catch (error) {
    if (!error.kind) throw error;
    event.failure = error.kind;
  }
  return { ...query, ...event };
}

const events = queries.map(observe);
process.stdout.write(JSON.stringify(events, (_, v) => typeof v === "bigint" ? JSON.rawJSON(String(v)) : v));

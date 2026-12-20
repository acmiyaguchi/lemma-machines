// Replay only the query part of each counter observation against a built module.
"use strict";
const assert = require("node:assert/strict");
const fs = require("node:fs");
const api = require(process.argv[2]);
const queries = JSON.parse(fs.readFileSync(0, "utf8"), (_, v, context) =>
  typeof v === "number" ? BigInt(context.source) : v);

function observe(query) {
  const event = {};
  try {
    let post;
    if (query.init) {
      post = api.initial(...query.init);
    } else {
      const [count, limit, mode, note] = query.pre;
      const state = Object.freeze({ count, limit, mode, ...(note.length ? { note: note[0] } : {}) });
      const input = { type: query.input };
      if (input.type === "add") input.by = query.args[0];
      if (input.type === "stop" && query.args[0].length) input.why = query.args[0][0];
      Object.freeze(input);
      try {
        event.enabled = api.enabled(state, input);
      } catch (error) {
        if (!["evaluation", "malformed"].includes(error.kind)) throw error;
      }
      [post, event.action] = api.stepWithAction(state, input);
      assert.notEqual(post, state);
      assert.notEqual(post, input);
      assert.deepEqual(api.step(state, input), post);
    }
    event.post = [post.count, post.limit, post.mode, Object.hasOwn(post, "note") ? [post.note] : []];
  } catch (error) {
    if (!error.kind) throw error;
    event.failure = error.kind;
  }
  return { ...query, ...event };
}

const events = queries.map(observe);
process.stdout.write(JSON.stringify(events, (_, v) => typeof v === "bigint" ? JSON.rawJSON(String(v)) : v));

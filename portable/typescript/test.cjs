// Check direct API calls that cannot all be represented as v1 trace slots.
"use strict";
const assert = require("node:assert/strict");
const api = require(process.argv[2]);
const max = (1n << 63n) - 1n;
const s = api.initial(3n);
assert.deepEqual(s, { count: 0n, limit: 3n, mode: "counting" });
for (const args of [[], [3], [3.5], [true], [3n, 0n], [max + 1n], [-max - 2n]])
  assert.throws(() => api.initial(...args), { kind: "malformed" });
assert.throws(() => api.initial(0n), { kind: "requirement", message: "requirement: 1" });
for (const [state, input] of [
  [s, null], [s, { type: "add" }], [s, { type: "add", by: 1 }],
  [s, { type: "add", by: max + 1n }], [s, { type: "reset", why: "" }],
  [s, { type: "stop", why: null }], [s, { type: "stop", why: "\ud800" }],
  [{ ...s, count: 0 }, { type: "stop" }], [{ ...s, mode: "unknown" }, { type: "stop" }],
  [{ ...s, extra: 0 }, { type: "reset" }], [null, { type: "reset" }],
]) {
  for (const op of [api.enabled, api.step, api.stepWithAction])
    assert.throws(() => op(state, input), { kind: "malformed" });
}
assert.throws(() => api.step(s, { type: "reset" }), { kind: "disabled" });
for (const op of [api.enabled, api.step, api.stepWithAction]) {
  assert.throws(() => op({ ...s, count: -max - 1n }, { type: "add", by: 1n }),
                { kind: "evaluation", message: "evaluation: integer overflow" });
}
assert.deepEqual(api.step(s, { type: "stop", why: undefined }), { ...s, mode: "stopped" });
assert.deepEqual(api.step(s, { type: "stop", why: "✓" }), { ...s, mode: "stopped", note: "✓" });

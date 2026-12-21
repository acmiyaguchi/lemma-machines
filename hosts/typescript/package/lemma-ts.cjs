#!/usr/bin/env node
// Runs the builder, which is Python with no dependencies of its own.
"use strict";
const { spawnSync } = require("node:child_process");
const path = require("node:path");

const python = process.env.LEMMA_PYTHON || "python3";
const need = "import sys; sys.exit(sys.version_info < (3, 12))";
if (spawnSync(python, ["-c", need]).status !== 0) {
  console.error(`lemma-ts: ${python} is not Python 3.12 or newer. Set LEMMA_PYTHON to one that is.`);
  process.exit(2);
}
const run = spawnSync(python, ["-B", path.join(__dirname, "ts_machine.py"), ...process.argv.slice(2)],
                      { stdio: "inherit" });
process.exit(run.status ?? 1);

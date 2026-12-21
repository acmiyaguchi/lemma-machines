# M8 ownership and compatibility baseline

This inventory describes commit `433a58d`, before the layout migration in [#42](https://github.com/acmiyaguchi/lemma-machines/issues/42).
The ownership table preserves the old paths for comparison with the [current layout](../AGENTS.md#layout).
The executable inventory in [scripts/m8/inventory.json](../scripts/m8/inventory.json) checks the relocated suite identities against the coverage recorded at that commit.

## Ownership

Every tracked file under the listed trees has the owner of the most specific matching row.
For files that had several responsibilities, the table lists the resulting owners.

| Files at `433a58d` | Owner and responsibility after migration |
| --- | --- |
| `src/lemma-machines/{ir,macros,fennel,wire}.fnl` | `hosts/fennel/`: source elaboration, macros, Lua emission and host codec |
| `src/lemma-machines/{domain,quint,tla}.fnl` | `verification/`: domains and checker adapters |
| `portable/lemma/`, `portable/{pyproject.toml,uv.lock,.python-version,test_portable.py}` | `hosts/python/`: Hy frontend, validators, runtime, codec, CLI and tests |
| `portable/typescript/`, `portable/ts_{machine,counter,replay}.py` | `hosts/typescript/`: TypeScript capture, build, JavaScript runtime, consumer and host tooling |
| `portable/{conformance,ts_conformance,ts_coverage,ts_models,observations,elaboration}.py`, `portable/bridge.fnl` | Split shared observations, case lookup, comparisons and launchers into `conformance/`; leave host implementation with its host and generic replay in `verification/` |
| `portable/lua.fnl` | `hosts/fennel/`: checked Lua execution adapter |
| `portable/fixtures/` | `ir/`: canonical machine and trace representation cases |
| `portable/machines/` | `examples/` for counter and turn; representation probes `clear` and `probe` in `ir/fixtures/` |
| `portable/{README.md,models.sh}` | Host guidance and shared orchestration, split according to their contents |
| `spec/machines/{tutorial,turn}/` | `examples/`: machine, domain, contract, tests and mutants together |
| `spec/machines/{shape-control,nullary-init,single-field,nullary-single}/` | `verification/`: checker shape regressions, domains and mutants |
| Remaining `spec/machines/` including `fixtures/` | `verification/`: independent interpreter, exploration, replay, fixtures, controls and their tests |
| `scripts/package/{build.mk.in,consumer-test.sh,counter/}` | `hosts/fennel/`: compiler packaging and external consumer |
| `scripts/package/{lemma-verify,verifier-test.sh}` | `verification/`: optional verifier packaging and external tests |
| `scripts/machines/export.fnl` | `hosts/fennel/`: public exporter |
| Remaining `scripts/machines/`, `scripts/spec/`, `scripts/lib/` | `verification/`: model generation, runners, relations and mutations |
| `scripts/demo.fnl` | `examples/`: tutorial demonstration |
| `scripts/busted-helper.lua` | Root shared test orchestration |
| `tests/{ir,profiles}_test.fnl` | `hosts/fennel/`: elaboration and host profile tests |
| `tests/{quint,preservation}_test.fnl` | `verification/`: adapter and preservation tests |
| `tests/chord_test.fnl` | `examples/chord/`: problem-specific tests |
| `examples/lib.fnl` | Split reusable search and replay into `verification/`; retain example construction helpers in `examples/` |
| Remaining `examples/` | `examples/`: policies, problem contracts, traces and reference comparisons |
| Root, `docs/`, `nix/`, `proofs/` | Shared orchestration, guides, tool environments and separate proof experiments |

## Compatibility and dependencies

The root [Makefile](../Makefile) assumes the current source and test paths and installs `macros`, `ir` and `fennel` under `share/lua/5.4/lemma-machines`, with `build.mk` tracking those dependencies.
The separate verifier installer copies the IR, Quint adapter and runner scripts into `libexec/lemma-machines`.
Its launcher accepts explicit machine and domain paths from an unrelated working directory.
Fennel scripts now search `hosts/fennel/src/?.fnl` for compiler modules and use repository-relative paths for development code.
[Model discovery](../verification/machines/discovery.fnl) scans `examples/*/machine.fnl` and `verification/fixtures/*/machine.fnl` for declarations with adjacent domains and mutants.
The default Nix shell supplies Lua, Fennel, Busted, Quint and Apalache; `.#typescript` adds Node and TypeScript and `.#alloy` adds Java, curl and jq.
The Python project uses `uv` and its locked Python environment, and TypeScript's Python build scripts import `lemma.schema` and other shared Python validators at build time.
Generated JavaScript runs independently of Python; generated Lua runs independently of Fennel, the interpreter and solvers.
Verification currently invokes the Fennel elaborator and its helpers, while the reference interpreter does not invoke the emitter or model checkers.

The following checks cover public interfaces and legacy selectors.

| Group | Interfaces and reproducible check |
| --- | --- |
| Fennel | `lemma-machines.macros`, `defmachine`, `machine-ir`, `initial`, `enabled`, `step`; `nix develop -c make demo check-package` |
| Export and verifier | `scripts/machines/export.fnl` and installed `lemma-verify`, `make install`, `uninstall`, `install-verifier`, `uninstall-verifier`; `nix develop -c make check-package check-package-models` |
| Python | `lemma.macros`, `lemma.codec`, `lemma.schema`, `lemma.backend.Machine`, `python -m lemma`; follow standalone commands in [the Python guide](../hosts/python/README.md#python-alone), then `nix develop -c make portable` |
| TypeScript | Counter CLI, source capture, CommonJS output and declaration types; `nix develop .#typescript -c make typescript` |
| Default and model targets | `test`, `check-machine-fixtures`, `check`, `models`, `check-machines`; `nix develop -c make check-machines` |
| Other targets | `explore`, `tlc`, `counts`, `examples`, `examples-tlc`, `chord-alloy`, `portable`, `portable-models`, `typescript-check`, `typescript-models`, `turn-correspondence`, `typescript-consumer`, `correspondence`, `proofs`; run the relevant commands below |
| Selectors | `TESTS`, `CASE`, `EXAMPLE`, `MACHINE`, `MACHINES`, `MUTANT`, `MACHINES_VERIFY`; exercise `make portable CASE=turn`, `make examples EXAMPLE=chord`, `make explore MACHINE=spec/machines/tutorial` and `MACHINES_VERIFY=0 make models MACHINES=spec/machines/tutorial` in the appropriate shell |

The [exporter compatibility script](../scripts/machines/export.fnl) forwards the original command to the Fennel host.
The root Make targets translate legacy directory selectors without keeping a second source tree.
The [worked examples](../examples/README.md) own their declarations, bounds, tests and contracts.
Counter and turn also supply the independent counts and missing and extra transitions used by the [correspondence checks](../verification/correspondence/check.fnl).

## Run and compare

Run `nix develop -c python3 scripts/m8/baseline.py` for the solver-free default suite, and `nix develop -c python3 scripts/m8/baseline.py --self-test` to prove that an absent suite and an unexpectedly passing negative control fail the inventory check.
The checker compares exact discovered file identities and required result markers, and fails on additions as well as removals so a reviewed inventory update is required.
`nix develop -c python3 scripts/m8/baseline.py --log PATH` can inspect a saved successful `make check` log, but the caller must separately verify its exit status.
Combine `--self-test --log PATH` to exercise the negative controls against an existing successful log without rerunning the suite.
The model inventory queries the same discovery function as the model drivers; generated families are explicitly listed in [examples/model-families.fnl](../examples/model-families.fnl) and compared separately.
A missing or malformed direct machine remains a model failure rather than becoming a generated family.
The baseline requires 75 Busted tests, 103 fixture cases per backend, six model suite identities and five example identities, as well as the corrupted expectations, steering mutant and differential emitter controls.
It asserts the 92 N=8 boards, Klotski's 116 moves and corrected Chord counts of 2,577 (`r=2`) and 17,851 (`r=3`).
The six model identities are discovered here, but simulation and proofs are not run by the offline checker.

Keep this baseline as a separate, opt-in check for changes to test discovery and coverage.
If a future change adds or moves a suite, review the inventory and controls together before updating the expected paths or counts.
Run `nix develop -c make check-machines` for the finite Quint simulations, fixture comparisons, mutants, Apalache obligations and external verifier.
Run `nix develop -c make portable` and `nix develop -c make portable-models` with `uv` installed; run `nix develop .#typescript -c make typescript` for JavaScript and the 168 counter and 2,279 turn queries.
Run `nix develop -c make tlc examples-tlc correspondence`, `nix develop .#alloy -c make chord-alloy` and `nix develop -c make proofs` separately when their documented prerequisites are available.
Report an unavailable run as skipped, not as a pass.
Runtime comparisons, bounded model results and formal proofs are distinct evidence; finite model results do not prove compiler correctness.

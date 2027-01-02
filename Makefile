include scripts/selectors.mk

TESTS ?= hosts/fennel/tests verification examples

# Source installation layout: the macro module and its compile-time
# dependencies, as .fnl sources under the LuaRocks-style Lua module tree.
PREFIX ?= /usr/local
LUA_VERSION ?= 5.4
LUA_SHARE = $(DESTDIR)$(PREFIX)/share/lua/$(LUA_VERSION)
LM_DIR = $(LUA_SHARE)/lemma-machines
INSTALL_FNL = macros ir fennel standalone
VERIFY_ROOT = $(DESTDIR)$(PREFIX)/libexec/lemma-machines
VERIFY_FILES = hosts/fennel/src/lemma-machines/ir.fnl verification/quint/quint.fnl \
               verification/lib/proc.fnl verification/machines/gen.fnl \
               verification/quint/scripts/check.fnl verification/quint/scripts/verify.fnl \
               hosts/fennel/src/lemma-machines/fennel.fnl \
               hosts/fennel/src/lemma-machines/macros.fnl \
               hosts/fennel/src/lemma-machines/wire.fnl \
               verification/machines/native.fnl \
               verification/correspondence/refinement.fnl \
               verification/domains/domain.fnl \
               verification/exploration/explorer.fnl \
               verification/exploration/progress.fnl \
               verification/exploration/search.fnl \
               verification/fixtures/runner.fnl \
               verification/reference/checked.fnl \
               verification/reference/interpreter.fnl \
               verification/replay/differential.fnl \
               verification/spec/check.fnl \
               verification/spec/graph.fnl \
               verification/spec/parse.fnl \
               verification/spec/safety.fnl \
               verification/spec/temporal.fnl

.PHONY: check test check-machine-fixtures check-package check-machines models demo install uninstall
check: test check-machine-fixtures check-package examples

test:
	busted --loaders=lua,fennel --helper=scripts/busted-helper.lua --pattern=_test $(call resolve-selectors,$(TESTS))

check-machine-fixtures:
	fennel verification/machines/fixtures.fnl

models:
	fennel verification/machines/check.fnl $(call resolve-selectors,$(MACHINES))

check-machines: check models
	$(MAKE) check-package-models

demo:
	fennel examples/counter/demo.fnl

check-package:
	sh hosts/fennel/package/consumer-test.sh
	sh verification/package/verifier-test.sh --offline

.PHONY: check-package-models install-verifier uninstall-verifier
check-package-models:
	sh verification/package/verifier-test.sh --models

install:
	mkdir -p "$(LM_DIR)"
	set -e; for f in $(INSTALL_FNL); do \
	  cp hosts/fennel/src/lemma-machines/$$f.fnl "$(LM_DIR)/$$f.fnl"; done
	sed 's/@MODULES@/$(INSTALL_FNL)/' hosts/fennel/package/build.mk.in > "$(LM_DIR)/build.mk"

uninstall:
	for f in $(INSTALL_FNL); do rm -f "$(LM_DIR)/$$f.fnl"; done
	rm -f "$(LM_DIR)/build.mk"
	-rmdir "$(LM_DIR)"

# Keep the optional development tools out of the Lua module search path.
install-verifier:
	set -e; for f in $(VERIFY_FILES); do \
	  mkdir -p "$(VERIFY_ROOT)/$$(dirname "$$f")"; \
	  cp "$$f" "$(VERIFY_ROOT)/$$f"; done
	mkdir -p "$(DESTDIR)$(PREFIX)/bin"
	install -m 755 verification/package/lemma-verify "$(DESTDIR)$(PREFIX)/bin/lemma-verify"
	install -m 755 verification/package/lemma-check "$(DESTDIR)$(PREFIX)/bin/lemma-check"

uninstall-verifier:
	rm -f "$(DESTDIR)$(PREFIX)/bin/lemma-verify" "$(DESTDIR)$(PREFIX)/bin/lemma-check"
	for f in $(VERIFY_FILES); do rm -f "$(VERIFY_ROOT)/$$f"; done
	-cd "$(VERIFY_ROOT)" && rmdir hosts/fennel/src/lemma-machines hosts/fennel/src hosts/fennel hosts verification/correspondence verification/domains verification/exploration verification/fixtures verification/reference verification/replay verification/spec verification/lib verification/machines verification/quint/scripts verification/quint verification
	-rmdir "$(VERIFY_ROOT)"

.PHONY: explore tlc counts
MACHINE ?= examples/counter
explore:
	fennel verification/machines/explore.fnl $(call resolve-selector,$(MACHINE)) $(MUTANT)

tlc:
	fennel verification/machines/tlc.fnl $(call resolve-selectors,$(MACHINES))

counts:
	fennel verification/machines/counts.fnl $(call resolve-selectors,$(MACHINES))

.PHONY: examples examples-tlc chord-alloy chord-progress
chord-progress:
	fennel verification/machines/chord-progress.fnl

examples:
	fennel examples/run.fnl $(EXAMPLE)

examples-tlc:
	sh examples/reference/check.sh

chord-alloy:
	sh examples/chord/reference.sh

.PHONY: portable portable-models
portable:
	cd hosts/python && PYTHONPATH=.:../../conformance uv run --locked python -m unittest -v
	cd hosts/python && PYTHONPATH=.:../../conformance uv run --locked python ../../conformance/surfaces.py
	cd hosts/python && PYTHONPATH=.:../../conformance uv run --locked python ../../conformance/conformance.py $(CASE)

portable-models:
	sh conformance/models.sh

.PHONY: typescript typescript-check typescript-models turn-correspondence typescript-consumer
typescript: typescript-check typescript-consumer typescript-models turn-correspondence

typescript-check:
	cd hosts/python && PYTHONPATH=.:../../conformance:../typescript uv run --locked python -u ../../conformance/ts_conformance.py $(CASE)

typescript-models:
	cd hosts/python && PYTHONPATH=.:../../conformance:../typescript uv run --locked python -u ../../conformance/ts_models.py counter

turn-correspondence:
	cd hosts/python && PYTHONPATH=.:../../conformance:../typescript uv run --locked python -u ../../conformance/ts_models.py turn

typescript-consumer:
	sh hosts/typescript/consumer.sh

.PHONY: correspondence batch-correspondence
batch-correspondence:
	set -e; work=$$(mktemp -d); trap 'rm -rf "$$work"' EXIT; \
	  fennel verification/correspondence/check.fnl "$$work" examples/batch

correspondence:
	set -e; work=$$(mktemp -d); trap 'rm -rf "$$work"' EXIT; \
	  fennel verification/correspondence/check.fnl "$$work" examples/counter

.PHONY: proofs
proofs:
	nix shell --impure --expr \
	  '(builtins.getFlake (toString ./.)).inputs.nixpkgs.legacyPackages.$${builtins.currentSystem}.lean4' \
	  -c sh -ec 'for file in proofs/*.lean; do lean -DwarningAsError=true "$$file"; done'

# One package per language in dist/, then each one installed away from here.
.PHONY: dist check-dist
dist:
	sh scripts/release.sh

check-dist: dist
	sh scripts/release-test.sh

.PHONY: verify verify-tlc check-spec-tlc
SOURCE ?= $(MACHINE)/machine.fnl
SPEC ?= $(MACHINE)/verify.fnl
verify:
	fennel verification/machines/verify.fnl "$(SOURCE)" "$(SPEC)"

verify-tlc: export SPEC_TLC = 1
verify-tlc: verify

check-spec-tlc:
	SPEC_TLC=1 $(MAKE) test TESTS=verification/spec

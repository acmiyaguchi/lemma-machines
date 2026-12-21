# Normalize only for matching legacy selectors; leave custom paths untouched.
strip-leading-dot = $(if $(filter ./%,$(1)),$(call strip-leading-dot,$(patsubst ./%,%,$(1))),$(1))
strip-trailing-slash = $(if $(filter %/,$(1)),$(call strip-trailing-slash,$(patsubst %/,%,$(1))),$(1))
selector-key = $(call strip-trailing-slash,$(call strip-leading-dot,$(1)))
legacy.spec/machines/tutorial := examples/counter
legacy.spec/machines/turn := examples/turn
legacy.spec/machines/fixtures := verification/fixtures
legacy.spec/machines/shape-control := verification/fixtures/shape-control
legacy.spec/machines/nullary-init := verification/fixtures/nullary-init
legacy.spec/machines/single-field := verification/fixtures/single-field
legacy.spec/machines/nullary-single := verification/fixtures/nullary-single
legacy.tests/chord_test.fnl := examples/chord/chord_test.fnl
legacy-roots := spec/machines/tutorial spec/machines/turn spec/machines/fixtures \
                spec/machines/shape-control spec/machines/nullary-init \
                spec/machines/single-field spec/machines/nullary-single tests/chord_test.fnl
legacy-path = $(foreach root,$(legacy-roots),$(if $(filter $(root) $(root)/%,$(1)),$(patsubst $(root)/%,$(legacy.$(root))/%,$(1)/)))
resolve-selector = $(if $(strip $(call legacy-path,$(call selector-key,$(1)))),$(call strip-trailing-slash,$(strip $(call legacy-path,$(call selector-key,$(1))))),$(1))
resolve-selectors = $(foreach selector,$(1),$(call resolve-selector,$(selector)))

TESTS ?= hosts/fennel/tests verification examples

# Source installation layout: the macro module and its compile-time
# dependencies, as .fnl sources under the LuaRocks-style Lua module tree.
PREFIX ?= /usr/local
LUA_VERSION ?= 5.4
LUA_SHARE = $(DESTDIR)$(PREFIX)/share/lua/$(LUA_VERSION)
LM_DIR = $(LUA_SHARE)/lemma-machines
INSTALL_FNL = macros ir fennel
VERIFY_ROOT = $(DESTDIR)$(PREFIX)/libexec/lemma-machines
VERIFY_FILES = hosts/fennel/src/lemma-machines/ir.fnl verification/quint/quint.fnl \
               verification/lib/proc.fnl verification/machines/gen.fnl \
               verification/quint/scripts/check.fnl verification/quint/scripts/verify.fnl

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

uninstall-verifier:
	rm -f "$(DESTDIR)$(PREFIX)/bin/lemma-verify"
	for f in $(VERIFY_FILES); do rm -f "$(VERIFY_ROOT)/$$f"; done
	-cd "$(VERIFY_ROOT)" && rmdir hosts/fennel/src/lemma-machines hosts/fennel/src hosts/fennel hosts verification/lib verification/machines verification/quint/scripts verification/quint verification
	-rmdir "$(VERIFY_ROOT)"

.PHONY: explore tlc counts
MACHINE ?= examples/counter
explore:
	fennel verification/machines/explore.fnl $(call resolve-selector,$(MACHINE)) $(MUTANT)

tlc:
	fennel verification/machines/tlc.fnl $(call resolve-selectors,$(MACHINES))

counts:
	fennel verification/machines/counts.fnl $(call resolve-selectors,$(MACHINES))

.PHONY: examples examples-tlc chord-alloy
examples:
	fennel examples/run.fnl $(EXAMPLE)

examples-tlc:
	sh examples/reference/check.sh

chord-alloy:
	sh examples/chord/reference.sh

.PHONY: portable portable-models
portable:
	cd hosts/python && PYTHONPATH=.:../../conformance uv run --locked python -m unittest -v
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

.PHONY: correspondence
correspondence:
	set -e; work=$$(mktemp -d); trap 'rm -rf "$$work"' EXIT; \
	  fennel verification/correspondence/check.fnl "$$work" examples/counter

.PHONY: proofs
proofs:
	nix shell --impure --expr \
	  '(builtins.getFlake (toString ./.)).inputs.nixpkgs.legacyPackages.$${builtins.currentSystem}.lean4' \
	  -c sh -ec 'for file in proofs/*.lean; do lean -DwarningAsError=true "$$file"; done'

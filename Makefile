TESTS ?= tests spec/machines examples/chord

# Source installation layout: the macro module and its compile-time
# dependencies, as .fnl sources under the LuaRocks-style Lua module tree.
PREFIX ?= /usr/local
LUA_VERSION ?= 5.4
LUA_SHARE = $(DESTDIR)$(PREFIX)/share/lua/$(LUA_VERSION)
LM_DIR = $(LUA_SHARE)/lemma-machines
INSTALL_FNL = macros ir fennel
VERIFY_ROOT = $(DESTDIR)$(PREFIX)/libexec/lemma-machines
VERIFY_FILES = src/lemma-machines/ir.fnl src/lemma-machines/quint.fnl \
               scripts/lib/proc.fnl scripts/machines/gen.fnl \
               scripts/spec/check.fnl scripts/spec/verify.fnl

.PHONY: check test check-machine-fixtures check-package check-machines models demo install uninstall
check: test check-machine-fixtures check-package examples

test:
	busted --loaders=lua,fennel --helper=scripts/busted-helper.lua --pattern=_test $(TESTS)

check-machine-fixtures:
	fennel scripts/machines/fixtures.fnl

models:
	fennel scripts/machines/check.fnl $(MACHINES)

check-machines: check models
	$(MAKE) check-package-models

demo:
	fennel scripts/demo.fnl

check-package:
	sh scripts/package/consumer-test.sh
	sh scripts/package/verifier-test.sh --offline

.PHONY: check-package-models install-verifier uninstall-verifier
check-package-models:
	sh scripts/package/verifier-test.sh --models

install:
	mkdir -p "$(LM_DIR)"
	set -e; for f in $(INSTALL_FNL); do \
	  cp src/lemma-machines/$$f.fnl "$(LM_DIR)/$$f.fnl"; done
	sed 's/@MODULES@/$(INSTALL_FNL)/' scripts/package/build.mk.in > "$(LM_DIR)/build.mk"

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
	install -m 755 scripts/package/lemma-verify "$(DESTDIR)$(PREFIX)/bin/lemma-verify"

uninstall-verifier:
	rm -f "$(DESTDIR)$(PREFIX)/bin/lemma-verify"
	for f in $(VERIFY_FILES); do rm -f "$(VERIFY_ROOT)/$$f"; done
	-cd "$(VERIFY_ROOT)" && rmdir src/lemma-machines src scripts/lib scripts/machines scripts/spec scripts
	-rmdir "$(VERIFY_ROOT)"

.PHONY: explore tlc counts
MACHINE ?= spec/machines/tutorial
explore:
	fennel scripts/machines/explore.fnl $(MACHINE) $(MUTANT)

tlc:
	fennel scripts/machines/tlc.fnl $(MACHINES)

counts:
	fennel scripts/machines/counts.fnl $(MACHINES)

.PHONY: examples examples-tlc chord-alloy
examples:
	fennel examples/run.fnl $(EXAMPLE)

examples-tlc:
	sh examples/reference/check.sh

chord-alloy:
	sh examples/chord/reference.sh

.PHONY: portable portable-models
portable:
	cd portable && uv run --locked python -m unittest -v
	cd portable && uv run --locked python conformance.py $(CASE)

portable-models:
	sh portable/models.sh

.PHONY: typescript typescript-check typescript-models turn-correspondence typescript-consumer
typescript: typescript-check typescript-consumer typescript-models turn-correspondence

typescript-check:
	cd portable && uv run --locked python -u ts_conformance.py $(CASE)

typescript-models:
	cd portable && uv run --locked python -u ts_models.py counter

turn-correspondence:
	cd portable && uv run --locked python -u ts_models.py turn

typescript-consumer:
	sh portable/typescript/consumer.sh

.PHONY: correspondence
correspondence:
	set -e; work=$$(mktemp -d); trap 'rm -rf "$$work"' EXIT; \
	  fennel scripts/machines/correspondence.fnl "$$work"

.PHONY: proofs
proofs:
	nix shell --impure --expr \
	  '(builtins.getFlake (toString ./.)).inputs.nixpkgs.legacyPackages.$${builtins.currentSystem}.lean4' \
	  -c sh -ec 'for file in proofs/*.lean; do lean -DwarningAsError=true "$$file"; done'

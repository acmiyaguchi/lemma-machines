TESTS ?= tests spec/machines

.PHONY: check test check-machine-fixtures check-machines models demo
check: test check-machine-fixtures

test:
	busted --loaders=lua,fennel --helper=scripts/busted-helper.lua --pattern=_test $(TESTS)

check-machine-fixtures:
	fennel scripts/machines/fixtures.fnl

models:
	fennel scripts/machines/check.fnl $(MACHINES)

check-machines: check models

demo:
	fennel scripts/demo.fnl

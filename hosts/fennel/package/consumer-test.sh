#!/bin/sh
# External consumer test for the source installation and rebuild rule (#7, #14).
#
# Installs the macro library with `make install` into a temporary prefix,
# compiles a counter machine from an unrelated temporary directory, runs the
# generated Lua under plain `lua` with a search path that holds only the
# consumer directory, then edits the installed emitter to show that generated
# Lua does not track macro changes and that a consumer build depending on the
# installed sources detects and rebuilds stale output.
#
# POSIX sh rather than Fennel: the point is to control the environment each
# tool sees, and the run step must not load Fennel at all.
#
#   sh hosts/fennel/package/consumer-test.sh      (run from the repository root)

set -eu

repo=$(pwd -P)
[ -f "$repo/hosts/fennel/src/lemma-machines/macros.fnl" ] || {
  echo "consumer-test: run from the repository root" >&2; exit 2; }

work=$(mktemp -d "${TMPDIR:-/tmp}/lemma-consumer.XXXXXX")
work=$(cd "$work" && pwd -P)
trap 'rm -rf "$work"' EXIT INT TERM
case "$work/" in "$repo/"*)
  echo "consumer-test: temp dir $work is inside the checkout" >&2; exit 2;; esac

prefix="$work/prefix"
consumer="$work/consumer"
mkdir -p "$consumer"

fail() { echo "consumer-test: FAIL: $*" >&2; exit 1; }
pass() { echo "consumer-test: ok: $*"; }

# Fennel and Lua must not find anything through the environment.
unset FENNEL_PATH FENNEL_MACRO_PATH LUA_INIT LUA_INIT_5_4 LUA_PATH_5_4 LUA_CPATH_5_4

make -s -C "$repo" install PREFIX="$prefix" >/dev/null
lib="$prefix/share/lua/5.4"
for f in macros ir fennel standalone; do
  [ -f "$lib/lemma-machines/$f.fnl" ] || fail "missing installed $f.fnl"
done
[ ! -e "$lib/lemma-machines/quint.fnl" ] || fail "quint.fnl is not a compile-time dependency"
[ -f "$lib/lemma-machines/build.mk" ] || fail "missing installed build rule"
pass "installed to $lib"

cp hosts/fennel/package/counter/counter.fnl "$consumer/"

# Use the public rule without listing compiler dependencies.
cat > "$consumer/Makefile" <<'EOF'
LM_LIB ?= /usr/local/share/lua/5.4
include $(LM_LIB)/lemma-machines/build.mk
$(eval $(call lemma_machine,counter.lua,counter.fnl))
$(eval $(call lemma_machine,build/other.lua,counter.fnl))
$(eval $(call lemma_machine,checked.lua,checked.fnl))
EOF

# The checked step comes from the same source with a different import.
sed 's/{: defmachine}/{:defmachine-checked defmachine}/' "$consumer/counter.fnl" > "$consumer/checked.fnl"
grep -q 'defmachine-checked' "$consumer/checked.fnl" || fail "checked import was not applied"

cat > "$consumer/run.lua" <<'EOF'
assert(not pcall(require, "fennel"), "fennel is reachable at run time")
assert(not pcall(require, "lemma-machines.ir"), "library is reachable at run time")
local counter = require("counter")
local start = counter.initial(2)
local s = start
for _ = 1, 2 do s = counter.step(s, {type = "tick"}) end
assert(s.n == 2 and s.limit == 2, "expected n=2 limit=2")
assert(start.n == 0 and start.limit == 2, "step mutated the initial state")
assert(#counter.enabled(s, {type = "tick"}) == 0, "tick enabled at the limit")
local ok, err = pcall(counter.step, s, {type = "tick"})
assert(not ok and string.find(err, "no action accepts input tick", 1, true))
local ok2, err2 = pcall(counter.initial, 0)
assert(not ok2)
local checked = require("checked")
local function failure(f, ...)
  local ok, e = pcall(f, ...)
  assert(not ok and type(e) == "table", "expected a classified failure")
  return e.failure, tostring(e)
end
local c = checked.step(checked.initial(2), {type = "tick"})
assert(c.n == 1 and c.limit == 2)
assert(failure(checked.initial, 0) == "requirement")
assert(failure(checked.initial, 1.5) == "malformed")
assert(failure(checked.step, {n = 2, limit = 2}, {type = "tick"}) == "disabled")
assert(failure(checked.step, {limit = 2}, {type = "tick"}) == "malformed")
local kind, text = failure(checked.step, {n = 0, limit = 2}, {type = "tock"})
assert(kind == "malformed" and text:find("unknown input tock", 1, true), text)
print(err2)
EOF

run_lua() {
  (cd "$consumer" && env -i PATH="$PATH" LUA_PATH="$consumer/?.lua" \
     LUA_CPATH="$consumer/?.so" lua run.lua)
}

# Negative control: without the installed macro path the compile must fail,
# so nothing from the checkout or the environment is leaking in.
if (cd "$consumer" && fennel --compile counter.fnl >/dev/null 2>&1); then
  fail "compiled without the installed macro path"
fi
pass "compile fails without the installed macro path"

(cd "$consumer" && make -s LM_LIB="$lib" counter.lua checked.lua)
[ -f "$consumer/counter.lua" ] || fail "counter.lua not generated"
[ -f "$consumer/checked.lua" ] || fail "checked.lua not generated"
! grep -Eq 'require *[("'"'"']' "$consumer/checked.lua" || fail "checked Lua calls require"
! grep -Eq 'require *[("'"'"']' "$consumer/counter.lua" || fail "generated Lua calls require"
msg=$(run_lua) || fail "generated Lua failed under plain lua"
case "$msg" in *"counter: init requirement 1 failed"*) ;;
  *) fail "unexpected init error: $msg";; esac
pass "generated Lua runs under plain lua with only the consumer on package.path"

(cd "$consumer" && make -s -q LM_LIB="$lib") || fail "fresh output reported stale"

# Transitive helper edit: change the installed emitter's requirement message.
# Sleep so the edit has a strictly newer mtime than counter.lua.
sleep 1
emitter="$lib/lemma-machines/fennel.fnl"
sed 's/": init requirement "/": init check "/' "$emitter" > "$emitter.new"
mv "$emitter.new" "$emitter"
grep -q '": init check "' "$emitter" || fail "emitter edit did not apply"

# Generated Lua does not track the edit: the stale file still has the old text.
msg=$(run_lua) || fail "stale Lua failed"
case "$msg" in *"init requirement 1 failed"*) ;;
  *) fail "expected stale output before rebuild: $msg";; esac
pass "existing generated Lua is unchanged by a library edit"

if (cd "$consumer" && make -s -q LM_LIB="$lib"); then
  fail "consumer build did not detect the stale output"
fi
pass "consumer build reports counter.lua out of date"

(cd "$consumer" && make -s LM_LIB="$lib")
msg=$(run_lua) || fail "rebuilt Lua failed"
case "$msg" in *"counter: init check 1 failed"*) ;;
  *) fail "rebuild did not pick up the emitter edit: $msg";; esac
pass "rebuild picks up the transitive emitter edit"

# A failed compile must leave the previous executable intact and stale.
cp "$consumer/counter.lua" "$work/previous.lua"
cp "$consumer/counter.fnl" "$work/previous.fnl"
sleep 1
printf '%s\n' '(defmachine invalid' >> "$consumer/counter.fnl"
if (cd "$consumer" && make -s LM_LIB="$lib") >"$work/failure.log" 2>&1; then
  fail "broken machine compiled successfully"
fi
grep -F counter.fnl "$work/failure.log" >/dev/null || fail "missing source diagnostic"
cmp "$work/previous.lua" "$consumer/counter.lua" || fail "failure clobbered previous output"
set -- "$consumer"/counter.lua.tmp.*
[ ! -e "$1" ] || fail "failed build left temporary output"
run_lua >/dev/null || fail "previous output no longer works"
pass "failed compilation preserves the previous plain Lua module"

sed 's/(defmachine counter$/(defmachine revised/' "$work/previous.fnl" > "$consumer/counter.fnl"
(cd "$consumer" && make -s LM_LIB="$lib" counter.lua build/other.lua)
msg=$(run_lua) || fail "recompiled machine failed"
case "$msg" in *"revised: init check 1 failed"*) ;;
  *) fail "rebuild missed machine edit: $msg";; esac
[ -s "$consumer/build/other.lua" ] || fail "nested output was not generated"
(cd "$consumer" && make -s -q LM_LIB="$lib" counter.lua build/other.lua) || fail "repaired output still stale"
pass "source edits rebuild both named outputs"

make -s -C "$repo" uninstall PREFIX="$prefix"
[ ! -e "$lib/lemma-machines/build.mk" ] || fail "uninstall left the build rule"
run_lua >/dev/null || fail "installed sources needed at runtime"
pass "standalone Lua still runs after uninstall"

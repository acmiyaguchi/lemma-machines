#!/bin/sh
# Install each package from dist/ in an empty directory and run the approval
# policy with it. All three must ask for and refuse the same calls.
set -eu
dist=$PWD/dist
docs=$PWD/docs/releases.md
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
(cd dist && sha256sum --quiet -c SHA256SUMS)
mkdir "$work/fennel" "$work/hy" "$work/ts"
cp examples/approval/policy.fnl examples/approval/domain.fnl "$work/fennel/"
cp examples/approval/policy.hy "$work/hy/"
cp examples/approval/policy.ts "$work/ts/"
unset PYTHONPATH NODE_PATH LUA_PATH FENNEL_PATH FENNEL_MACRO_PATH || true
want="ask 1 shell, run 2 read, run 1 shell, run 3 shell, refuse 4 busy"
same() { [ "$2" = "$want" ] || { echo "release-test: $1 gave: $2" >&2; exit 1; }; echo "release-test: $1 package works"; }

cd "$work/fennel"
tar -xzf "$dist"/lemma-machines-fennel-*.tar.gz
mv lemma-machines-fennel-* tools
cat > Makefile <<'M'
include tools/share/lua/5.4/lemma-machines/build.mk
$(eval $(call lemma_machine,policy.lua,policy.fnl))
M
make -s policy.lua
tools/bin/lemma-check policy.fnl domain.fnl
rm -rf tools
same Fennel "$(lua - <<'L'
local m, log = dofile("policy.lua"), {}
local s = m.initial()
for _, i in ipairs {{type="request", tool="shell"}, {type="request", tool="read"},
    {type="answer", id=1, choice="always"}, {type="request", tool="shell"}, {type="request", tool="shell"}} do
  local out
  s, out = m.step(s, i)
  for _, o in ipairs(out) do
    log[#log + 1] = o.type .. " " .. (o.id or o["call-id"]) .. " " .. (o.reason or o["call-tool"])
  end
end
io.write(table.concat(log, ", "))
L
)"

cd "$work/hy"
uv venv --quiet --python 3.12
VIRTUAL_ENV=$PWD/.venv uv pip install --quiet "$dist"/lemma_machines-*.whl
.venv/bin/lemma-hy export policy.hy > policy.ir
same Hy "$(.venv/bin/python - <<'P'
from lemma.backend import Machine
from lemma.codec import read
m, log = Machine(read("ir", open("policy.ir").read())), []
s = m.initial()
for i in ({"type": "request", "tool": "shell"}, {"type": "request", "tool": "read"},
          {"type": "answer", "id": 1, "choice": "always"},
          {"type": "request", "tool": "shell"}, {"type": "request", "tool": "shell"}):
    s, out = m.step(s, i)
    log += [f"{o['type']} {o.get('id', o.get('call-id'))} {o.get('reason', o.get('call-tool'))}" for o in out]
print(", ".join(log))
P
)"

cd "$work/ts"
echo '{ "private": true }' > package.json
npm install --silent --no-audit --no-fund "$dist"/lemma-machines-typescript-*.tgz typescript@5.9
LEMMA_PYTHON="$work/hy/.venv/bin/python" npx --no-install lemma-ts build policy.ts out
# The editor sees the declaration library through the package's types.
# Two policies in one project must not see each other's names.
mkdir policies
cp policy.ts policies/one.ts
cp policy.ts policies/two.ts
sed -n '/^```json$/,/^```$/p' "$docs" | sed '1d;$d' > policies/tsconfig.json
npx --no-install tsc -p policies
rm -rf node_modules
same TypeScript "$(node - <<'J'
const m = require("./out/policy.cjs");
let s = m.initial(), out;
const log = [];
for (const i of [{ type: "request", tool: "shell" }, { type: "request", tool: "read" },
                 { type: "answer", id: 1n, choice: "always" },
                 { type: "request", tool: "shell" }, { type: "request", tool: "shell" }]) {
  [s, out] = m.step(s, i);
  for (const o of out) log.push(`${o.type} ${o.id ?? o["call-id"]} ${o.reason ?? o["call-tool"]}`);
}
console.log(log.join(", "));
J
)"

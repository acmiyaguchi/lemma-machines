#!/bin/sh
# Build one package per language into dist/. An argument is the expected version.
set -eu
version=$(sed -n 's/^version = "\(.*\)"$/\1/p' hosts/python/pyproject.toml)
fail() { echo "release: $*" >&2; exit 1; }
[ "${1:-$version}" = "$version" ] || fail "asked for $1, but the packages say $version"
grep -qF "\"version\": \"$version\"" hosts/typescript/package/package.json || fail "package.json is not at $version"
awk -v v="$version" '$0 ~ /^## / { on = ($2 == v); next } on' CHANGELOG.md | grep -q . || fail "CHANGELOG.md has no section $version"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
rm -rf dist
mkdir dist
out=$PWD/dist

# Fennel: the installed tree, which finds its own files wherever it is unpacked.
name=lemma-machines-fennel-$version
make -s install install-verifier PREFIX="$work/$name" DESTDIR=
cp LICENSE docs/releases.md "$work/$name/"
tar -C "$work" --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner -czf "$out/$name.tar.gz" "$name"

# Hy: a wheel.
mkdir "$work/hy"
cp -r hosts/python/lemma hosts/python/pyproject.toml LICENSE "$work/hy/"
rm -rf "$work/hy/lemma/__pycache__"
uv build --quiet --wheel --out-dir "$work/wheel" "$work/hy"
cp "$work"/wheel/*.whl "$out/"

# TypeScript: an npm package that carries the Python modules its builder needs.
mkdir -p "$work/ts/lemma"
cp hosts/typescript/package/* hosts/typescript/capture.cjs hosts/typescript/runtime.cjs \
   hosts/typescript/machine.d.ts hosts/typescript/ts_machine.py LICENSE "$work/ts/"
cp docs/releases.md "$work/ts/README.md"
for m in __init__ codec elaborate forms schema; do cp "hosts/python/lemma/$m.py" "$work/ts/lemma/"; done
(cd "$work/ts" && npm pack --silent --pack-destination "$work" >/dev/null)
mv "$work/lemma-machines-$version.tgz" "$out/lemma-machines-typescript-$version.tgz"

(cd dist && sha256sum -- * > SHA256SUMS && cat SHA256SUMS)

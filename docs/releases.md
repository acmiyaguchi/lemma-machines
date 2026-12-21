# Lemma Machines packages

Each [release](https://github.com/acmiyaguchi/lemma-machines/releases) has one package per language and a `SHA256SUMS` file.
They are build tools, so an application needs one while building and only sometimes while running.

| Package | Needs to build | Needs to run a policy |
| --- | --- | --- |
| `lemma-machines-fennel-VERSION.tar.gz` | Fennel, Lua 5.4, GNU Make | Lua |
| `lemma_machines-VERSION-py3-none-any.whl` | Python 3.12 or newer | The same package |
| `lemma-machines-typescript-VERSION.tgz` | Node 22, TypeScript 5.9, Python 3.12 or newer | Node |

The repository is private, so sign in with `gh` before downloading.

```sh
gh release download v0.1.0 --repo acmiyaguchi/lemma-machines
sha256sum -c SHA256SUMS
```

## Fennel

Unpack the archive anywhere, and include its Make rule.

```sh
mkdir -p tools && tar -xzf lemma-machines-fennel-0.1.0.tar.gz --strip-components=1 -C tools
```

```make
include tools/share/lua/5.4/lemma-machines/build.mk
$(eval $(call lemma_machine,policy.lua,policy.fnl))
```

`make policy.lua` writes a Lua module that requires nothing.
`tools/bin/lemma-check policy.fnl domain.fnl` checks its invariants with Fennel alone.
`tools/bin/lemma-verify` also needs Quint and Apalache.

This is the only package with the checkers.

## Hy

```sh
uv pip install lemma_machines-0.1.0-py3-none-any.whl
lemma-hy export policy.hy > policy.ir
```

```python
from lemma.backend import Machine
from lemma.codec import read

policy = Machine(read("ir", open("policy.ir").read()))
state = policy.initial()
```

In Hy, `(require lemma.macros [defmachine])` gives the macro directly.

## TypeScript

```sh
npm install --save-dev ./lemma-machines-typescript-0.1.0.tgz typescript@5.9
npx lemma-ts build policy.ts out
```

This writes `out/policy.cjs` and its types in `out/policy.d.cts`.
For editor support, keep policies in a directory with this `tsconfig.json`.

```json
{
  "compilerOptions": {
    "strict": true, "noEmit": true, "target": "es2022", "lib": ["es2022"],
    "types": ["lemma-machines"], "moduleDetection": "force"
  }
}
```

Set `LEMMA_PYTHON` if `python3` is older than 3.12.

## Making a release

1. Set the version in `hosts/python/pyproject.toml` and `hosts/typescript/package/package.json`, and add its section to `CHANGELOG.md`.
2. Run `nix develop .#typescript -c make check-dist` to build the packages and use each one away from the checkout.
3. Push a tag such as `v0.1.0`. The [workflow](https://github.com/acmiyaguchi/lemma-machines/blob/main/.github/workflows/release.yml) repeats the fast checks and publishes the packages.

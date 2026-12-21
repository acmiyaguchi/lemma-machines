# Fennel and Lua

The [macros](src/lemma-machines/macros.fnl) pass unexpanded declarations to the [elaborator](src/lemma-machines/ir.fnl).
The [emitter](src/lemma-machines/fennel.fnl) generates code for ordinary Lua 5.4.
The separate [checked Lua adapter](lua.fnl) runs portable v1 exports.
See the [counter](../../examples/counter/README.md) for a complete policy and the [installation guide](../../docs/machine-language.md#using-the-library-outside-this-repository) for external builds.

## Exporting Fennel from another project

With Fennel and Lua 5.4 available, use the absolute path to the checkout's exporter from any directory.

```sh
fennel /path/to/lemma-machines/scripts/machines/export.fnl "$PWD/machine.fnl" > machine.ir
```

Supply trusted source containing exactly one top-level defmachine declaration in the [supported language](../../docs/machine-language.md).
The exporter parses the file without executing surrounding forms or expanding user macros.
It writes one canonical v1 document to stdout without a trailing newline.
Errors go to stderr with a nonzero exit and no partial document.
Use the same source path for reproducible locations.
The matrix removes only location fields when comparing declarations from different files.

Add `--expand` before the filename to print the declaration with every `on`, `choose` and `let` rewritten to plain actions.
The output is itself a machine with the same meaning.

The public script delegates to [the host exporter](bin/export.fnl).
Run `nix develop -c make check-package` for the standalone consumer and offline verifier checks.

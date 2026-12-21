;; Compatibility entry point for the documented standalone exporter.
(local script (assert (. arg 0)))
(local root (or (script:match "^(.*)/scripts/machines/export%.fnl$") "."))
(set (. arg 0) (.. root "/hosts/fennel/bin/export.fnl"))
((. (require :fennel) :dofile) (. arg 0))

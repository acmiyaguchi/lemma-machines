;; Discover direct machine suites, with generated families registered by examples.
(local proc (require :verification.lib.proc))
(local families (require :examples.model-families))
(local M {})

(fn M.classify []
  (let [suites [] dynamic []]
    (each [_ path (ipairs (proc.lines "find examples verification/fixtures -mindepth 2 -maxdepth 2 -name machine.fnl | sort"))]
      (let [dir (assert (path:match "^(.*)/machine%.fnl$"))]
        (table.insert (if (. families dir) dynamic suites) dir)))
    (values suites dynamic)))

(fn M.suites [] (M.classify))
M

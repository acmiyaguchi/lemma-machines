;; Discover direct machine suites; Chord builds policy variants dynamically.
(local proc (require :verification.lib.proc))
(local M {})
(fn M.suites []
  (proc.lines "find examples verification/fixtures -mindepth 2 -maxdepth 2 -name machine.fnl ! -path examples/chord/machine.fnl -exec dirname {} \\; | sort"))
M

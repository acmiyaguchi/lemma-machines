;; Check one trusted machine and its companion. Each failure includes a
;; replayed v1 trace on request and the boundary of the repeating suffix.
(local fennel (require :fennel))
(set fennel.path (.. "./hosts/fennel/src/?.fnl;./?.fnl;" fennel.path))
(set fennel.macro-path (.. "./hosts/fennel/src/?.fnl;" fennel.macro-path))
(local check (require :verification.spec.check))
(local runner (require :verification.fixtures.runner))
(local wire (require :lemma-machines.wire))

(fn read [filename] {: filename :text (runner.read-file filename)})
(assert (= 2 (length arg)) "usage: verify.fnl machine.fnl companion.fnl")
(local tlc (= "1" (os.getenv :SPEC_TLC)))
(var failed false)
(each [_ r (ipairs (check.run (read (. arg 1)) (read (. arg 2)) tlc))]
  (let [hit r.hit
        status (if hit "FAIL" (> (length r.missing) 0) "INFEASIBLE"
                   (> (length r.vacuous) 0) "VACUOUS" "PASS")]
    (print (string.format "%s %s/%s (%d roots, %d states%s)" status r.environment r.name
                          r.roots r.states (if tlc ", TLC agrees" "")))
    (when (not= status "PASS") (set failed true))
    (when (> (length r.missing) 0)
      (print (.. "  no admissible run from roots " (table.concat r.missing ", "))))
    (each [_ location (ipairs r.vacuous)]
      (print (.. "  unreachable trigger at " location)))
    (when hit
      (let [events (. (wire.read :trace hit.trace) :events)]
        (when hit.violation
          (print (.. "  first violation at step " hit.violation)))
        (print (.. "  suffix starts after " (- hit.start 1) " steps, "
                   (if hit.terminal "terminal stutter" "loop") " after " (- hit.boundary 1) " steps"))
        (print (.. "  " (table.concat (fcollect [i 2 (length events)] (. events i :input)) " ")))
        (when (os.getenv :SHOW_TRACE) (print hit.trace))))))
(when failed (os.exit 1))

;; Deterministic assertions over the generated pure definitions. Share state
;; and input literals so the complete turn relation fits in a small module.
(local quint (require :verification.quint.quint))
(local runner (require :verification.fixtures.runner))
(local M {})
(local checked (require :verification.reference.checked))
(local interp (require :verification.reference.interpreter))
(local edit (. (require :verification.lib.mutants) :replace-once))

;; Mutate the source assumption, elaborate it independently, and ask Quint
;; whether the handwritten excluded call remains disabled in the same state.
(fn assumption-control [ctx bounds control]
  (let [mutant (assert (checked.parse (edit ctx.text control.from control.to) ctx.filename))
        native (interp.load ctx.m)
        changed (interp.load mutant)
        state (accumulate [s (interp.initial native (. ctx.d.params (or control.params-index 1))) _ call (ipairs control.prefix)]
                (interp.step native s call))
        input control.input
        model (assert (string.match (quint.model mutant bounds) "^(.*)}%s*$"))]
    (assert (= 0 (length (interp.enabled native state input))))
    (assert (> (length (interp.enabled changed state input)) 0))
    (ctx.write "control.qnt"
      (.. model "  run excludedResumeTest = assert(not(accepts("
          (quint.state-literal mutant state) ", " (quint.input-literal mutant input) ")))\n}\n"))
    (let [log (ctx.run "sh -c 'if quint test control.qnt --backend=typescript; then exit 1; fi'")]
      (assert (and (log:find "excludedResumeTest") (log:find "1 failed") (log:find "QNT508") (log:find "Assertion failed")) log)
      (print "Quint assumption control detected excluded resume" (runner.view input)))))

(fn domains [m d]
  (let [parts []
        args (icollect [_ p (ipairs d.params)] (quint.param-literals m p))]
    (each [i p (ipairs m.params)]
      (let [seen {}
            vals (icollect [_ tuple (ipairs args)]
                   (let [v (. tuple i)]
                     (when (not (. seen v))
                       (tset seen v true)
                       v)))]
        (table.insert parts (.. "P_" (quint.mangle p.name) " == Set(" (table.concat vals ", ") ")"))))
    (table.insert parts (.. "INPUTS == Set("
                            (table.concat (icollect [i _ (ipairs d.inputs)] (.. "input" i)) ", ") ")"))
    (.. "and { " (table.concat parts ", ") " }")))

(fn predicate [m]
  (let [parts ["accepts(src, queryInput) == (label != \"none\")"
               "enabledCount(src, queryInput) == (if (label == \"none\") 0 else 1)"
               "actionOf(src, queryInput) == label"
               "successor(src, queryInput) == dst"]]
    (each [_ a (ipairs m.actions)]
      (table.insert parts (.. "g_" (quint.mangle a.name) "(src, queryInput) == (label == \"" a.name "\")")))
    (.. "  pure def agrees(src: State, queryInput: Input, label: str, dst: State): bool = and {\n    "
        (table.concat parts ",\n    ") "\n  }")))

(fn M.check [ctx bounds]
  (let [{: m : d : roots : rows : result} ctx
        lines [(assert (string.match (quint.model m bounds) "^(.*)}%s*$")) (predicate m)]
        names {}
        separate ctx.expectations.separate-queries?]
    (var tests 0)
    (var queries 0)
    (fn test [name claim]
      (set tests (+ tests 1))
      (table.insert lines (.. "  run " name "Test = assert(" claim ")")))
    (each [i input (ipairs d.inputs)]
      (table.insert lines (.. "  pure val input" i ": Input = " (quint.input-literal m input))))
    (each [i row (ipairs rows)]
      (tset names (runner.view row.pre) (.. "node" i))
      (table.insert lines (.. "  pure val node" i ": State = " (quint.state-literal m row.pre))))
    (test :domains (domains m d))
    (each [k post (ipairs roots)]
      (test (.. "init" k) (quint.expectation m {:init (. d.params k) : post})))
    (each [i row (ipairs rows)]
      (let [parts []]
        (each [k r (ipairs row.decisions)]
          ;; The pure successor function returns its argument on a disabled
          ;; input. Only accepts=true contributes a machine transition.
          (let [dst (assert (. names (runner.view (or r.post row.pre))))
                claim (.. "agrees(node" i ", input" k ", \"" (or r.action :none) "\", " dst ")")]
            (set queries (+ queries 1))
            (if separate
                (test (.. "node" i "choice" k) claim)
                (table.insert parts claim))))
        (when (not separate)
          (test (.. "node" i) (.. "and {\n    " (table.concat parts ",\n    ") "\n  }")))))
    (assert (= queries result.queries))
    (ctx.write "model.qnt" (.. (table.concat lines "\n") "\n}\n"))
    (let [log (ctx.run "quint test model.qnt --backend=typescript")]
      (assert (= tests (tonumber (log:match "(%d+) passing"))) log)
      (print "Quint pure relation:" tests "tests passed," (length roots) "initializations," queries "queries"))
    (when ctx.expectations.assumption-control
      (assumption-control ctx bounds ctx.expectations.assumption-control))))

M

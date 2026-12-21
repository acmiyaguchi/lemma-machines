;; TLC checks temporal logic over the same finite labelled graph as native SCCs.
;; Toggle a bit so repeated identical operations count as nonstuttering steps.
(local proc (require :verification.lib.proc))
(local graph-api (require :verification.spec.graph))
(local M {})

(fn formula [g x]
  (let [args (icollect [_ child (ipairs (or x.args []))] (formula g child))
        [a b] args]
    (case x.op
      :atom (let [good (icollect [i (ipairs g.nodes)]
                         (when (graph-api.atom g i x.expr) i))]
              (.. "(v \\in {" (table.concat good ",") "})"))
      :always (.. "([]" a ")")
      :eventually (.. "(<>" a ")")
      :not (.. "(~" a ")")
      :leads-to (.. "(" a " ~> " b ")")
      :implies (.. "(" a " => " b ")")
      :and (.. "(" (table.concat args " /\\ ") ")")
      :or (.. "(" (table.concat args " \\/ ") ")")
      _ (error (.. "unknown temporal operator " x.op)))))

(fn claim [graph property]
  (var result (formula graph property.body))
  (each [_ assumption (ipairs graph.env.assume)]
    (set result (.. "(" (formula graph assumption) " => " result ")")))
  result)

(fn M.model [graph ?start ?property]
  (let [labels {}
        rows []
        good []
        fairness []]
    (var serial 0)
    (each [i node (ipairs graph.nodes)]
      (when node.goal (table.insert good i))
      (local edges [])
      (each [_ e (ipairs node.edges)]
        (when (not (. labels e.tag))
          (set serial (+ 1 serial))
          (tset labels e.tag serial)
          (let [mode (if (= graph.fairness :strong) :strong-fair (?. graph :env :fair e.tag))]
            (when mode
              (table.insert fairness (.. " /\\ " (if (= mode :weak-fair) "WF" "SF")
                                         "_vars(Take(" serial "))")))))
        (table.insert edges (.. "<<" (. labels e.tag) "," e.to ">>")))
      (table.insert rows (.. "{" (table.concat edges ",") "}")))
    (values
      (table.concat
        ["---- MODULE Progress ----"
         "VARIABLES v, pulse, last"
         "vars == <<v, pulse, last>>"
         (.. "Rows == <<" (table.concat rows ",\n") ">>")
         (.. "Goal == v \\in {" (table.concat good ",") "}")
         (.. "Init == v \\in {" (table.concat (if ?start [?start] graph.roots) ",") "} /\\ pulse = FALSE /\\ last = 0")
         "Move(e) == v' = e[2] /\\ pulse' = ~pulse /\\ last' = e[1]"
         "Take(k) == \\E e \\in Rows[v] : e[1] = k /\\ Move(e)"
         "Next == \\E e \\in Rows[v] : Move(e)"
         "Spec == Init /\\ [][Next]_vars /\\ WF_vars(Next)"
         (table.concat fairness "\n")
         (.. "Convergence == " (if ?property (claim graph ?property) "<>[]Goal"))
         "===="] "\n")
      "SPECIFICATION Spec\nPROPERTY Convergence\n")))

(fn M.run [model cfg ?require-loop]
  (let [dir (proc.mktemp-dir :lemma-progress)]
    (assert (not= "" dir))
    (each [ext data (pairs {:tla model :cfg cfg})]
      (with-open [out (assert (io.open (.. dir "/Progress." ext) :w))]
        (out:write data)))
    (let [p (assert (io.popen (.. "cd " (proc.q dir)
                                  " && tlc -workers 1 -lncheck final -deadlock Progress 2>&1")))
          text (p:read :*a)
          ok (p:close)]
      (proc.rm-rf dir)
      (if (and ok (text:find "No error has been found" 1 true)) true
          (and (not ok)
               (or (text:find "Temporal properties were violated" 1 true)
                   (text:find "Property Convergence is violated" 1 true)
                   (text:find "Invariant Convergence is violated" 1 true))
               (or (not ?require-loop) (text:find "Back to state" 1 true))) false
          (error (proc.tail text 30))))))

M

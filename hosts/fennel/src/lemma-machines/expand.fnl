;; Print an elaborated machine as plain source: one action per decision, with
;; every on, choose and let already rewritten. Development tooling only. The
;; result is itself a machine, so elaborating it again must give the same IR.
(local ir (require :lemma-machines.ir))
(local M {})

(fn expr [e]
  (case e.op
    :lit (if (= :string (type e.value)) (string.format "%q" e.value) (tostring e.value))
    :none "nil"
    :some (expr e.arg)
    :state (.. "state." e.field)
    :input (.. "input." e.field)
    :var e.name
    _ (.. "(" (if (= e.op :call) e.name e.op) " "
          (table.concat (icollect [_ a (ipairs e.args)] (expr a)) " ") ")")))

(fn fields [xs value]
  (.. "{" (table.concat (icollect [_ x (ipairs xs)]
                          (.. ":" (or x.name x.field) " " (value x))) " ") "}"))

(fn types [xs] (fields xs #(ir.type-string $1.type)))
(fn values-of [xs] (fields xs #(expr $1.value)))
(fn params [xs]
  (.. "[" (table.concat (icollect [_ p (ipairs xs)]
                          (.. p.name " " (ir.type-string p.type))) " ") "]"))

(fn M.action [a]
  (.. "(action " a.name " :" a.input "\n    " (expr a.guard) "\n    "
      (values-of a.update)
      (table.concat (icollect [_ e (ipairs (or a.emit []))]
                      (let [text (.. "(emit :" e.kind " " (values-of e.fields) ")")]
                        (.. "\n    " (if e.when (.. "(when " (expr e.when) " " text ")") text))))) ")"))

(fn M.machine [m]
  (ir.assert-printable m)
  (let [out [(.. "(defmachine " m.name) (.. "  (state " (types m.state) ")")]
        add #(table.insert out (.. "  " $1))]
    (each [_ i (ipairs m.inputs)] (add (.. "(input :" i.kind " " (types i.fields) ")")))
    (each [_ o (ipairs (or m.outputs []))]
      (add (.. "(output :" o.kind " " (types o.fields) ")")))
    (each [_ h (ipairs m.helpers)]
      (add (.. "(defn " h.name " " (params h.params) " " (expr h.body) ")")))
    (add (.. "(init " (params m.params) " "
             (table.concat (icollect [_ r (ipairs m.init.requires)]
                             (.. "(requires " (expr r) ") ")))
             (values-of m.init.fields) ")"))
    (each [_ a (ipairs m.actions)] (add (M.action a)))
    (each [_ i (ipairs m.invariants)]
      (add (.. "(invariant " i.name " " (expr i.expr) ")")))
    (.. (table.concat out "\n") ")\n")))

M

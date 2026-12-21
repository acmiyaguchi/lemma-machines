;; Emit a finite TLA+ module directly from checked declarations and domains.
;; The VIEW hides the last choice from state identity, retaining it in traces.
(local domain (require :verification.domains.domain))
(local M {})

(fn hex [s]
  (pick-values 1 (s:gsub "." #(string.format "%02X" (string.byte $)))))
(fn field [s] (.. "f" (hex s)))
(fn var-name [s] (.. "v" (hex s)))
(fn literal [x ?t]
  (if (and ?t (= ?t.kind :option))
      (if (= nil x) "<<>>" (.. "<<" (literal x) ">>"))
      (= :string (type x)) (.. "\"x" (hex x) "\"")
      (= :boolean (type x)) (if x "TRUE" "FALSE")
      (= :integer (math.type x)) (tostring x)
      (error "invalid TLC literal")))

(fn call [name args]
  (.. "h" (hex name)
      (if (= 0 (length args)) "" (.. "(" (table.concat args ", ") ")"))))

(local operators {:and "/\\" :or "\\/" :not= "#" :>= ">=" :<= "<="
                  :< "<" :> ">" "=" "=" "+" "+" "-" "-"})

(fn expr [e]
  (let [args (icollect [_ a (ipairs (or e.args []))] (expr a))
        [a b] args]
    (case e.op
      :lit (literal e.value)
      :none "<<>>"
      :some (.. "<<" (expr e.arg) ">>")
      :var (var-name e.name)
      :state (.. "s." (field e.field))
      :input (.. "inp." (field e.field))
      :call (call e.name args)
      :not (.. "(~" a ")")
      :some? (.. "(" a " # <<>>)")
      :default (.. "(IF " a " = <<>> THEN " b " ELSE " a "[1])")
      :if (let [n (length args)]
            (var tail (. args n))
            (for [i (- n 2) 1 -2]
              (set tail (.. "(IF " (. args i) " THEN " (. args (+ i 1)) " ELSE " tail ")")))
            tail)
      op (.. "(" (table.concat args (.. " " (assert (. operators op) op) " ")) ")"))))

(fn record [parts] (.. "[" (table.concat parts ", ") "]"))
(fn tuple [xs] (.. "<<" (table.concat xs ", ") ">>"))
(fn conjunction [xs] (if (= 0 (length xs)) "TRUE" (table.concat xs " /\\ ")))

(fn assignments [m updates initial]
  (let [given (collect [_ u (ipairs updates)] u.field u.value)]
    (record (icollect [_ f (ipairs m.state)]
              (let [k (field f.name)
                    e (. given f.name)]
                (.. k " |-> " (if e (expr e) initial "<<>>" (.. "s." k))))))))

(fn input-records [m d]
  (let [types {}
        keys []]
    (each [_ i (ipairs m.inputs)]
      (each [_ f (ipairs i.fields)]
        (when (not (. types f.name)) (table.insert keys f.name))
        (tset types f.name f.type)))
    (table.sort keys)
    (tuple (icollect [_ row (ipairs d.inputs)]
             (let [parts [(.. "tag |-> " (literal row.type))]]
               (each [_ k (ipairs keys)]
                 (let [t (. types k)
                       v (. row k)
                       filler (case t.kind :bool false :int 0 :option nil :enum (. t.values 1) _ "")]
                   (table.insert parts (.. (field k) " |-> "
                                           (literal (if (= v nil) filler v) t)))))
               (record parts))))))

(fn M.model [m bounds]
  (let [d (domain.build m bounds)
        lines ["---- MODULE Machine ----" "EXTENDS Integers, Sequences"
               "VARIABLES s, choice" "Projection == s"]
        checks []
        guards []]
    (fn line [...] (table.insert lines (table.concat [...])))
    (line "Inputs == " (input-records m d))
    (line "Params == " (tuple (icollect [_ args (ipairs d.params)]
                              (tuple (icollect [i p (ipairs m.params)]
                                       (literal (. args i) p.type))))))
    (line "States == " (record (icollect [i f (ipairs m.state)]
                                  (let [vs (icollect [_ v (ipairs (. d.state i :values))]
                                              (literal (if (= v d.absent) nil v) f.type))]
                                    (.. (field f.name) " : {" (table.concat vs ", ") "}")))))
    (each [_ h (ipairs m.helpers)]
      (line (call h.name (icollect [_ p (ipairs h.params)] (var-name p.name)))
            " == " (expr h.body)))
    (line "Init == \\E k \\in DOMAIN Params : ")
    (each [i p (ipairs m.params)]
      (line "  LET " (var-name p.name) " == Params[k][" i "] IN"))
    (line "  (" (conjunction (icollect [_ r (ipairs m.init.requires)] (expr r)))
          ") /\\ choice = k /\\ s = " (assignments m m.init.fields true))
    (each [i a (ipairs m.actions)]
      (line "Guard" i "(inp) == inp.tag = " (literal a.input) " /\\ " (expr a.guard))
      (table.insert guards (.. "Guard" i "(inp)")))
    (line "Accept(inp) == " (table.concat guards " \\/ "))
    (line "Successor(inp) ==")
    (each [i a (ipairs m.actions)]
      (line "  IF " (. guards i) " THEN " (assignments m a.update false) " ELSE"))
    (line "  s")
    (line "Next == \\E k \\in DOMAIN Inputs : Accept(Inputs[k]) /\\ "
          "choice' = k /\\ s' = Successor(Inputs[k])")
    (line "Count(inp) == " (table.concat (icollect [_ g (ipairs guards)]
                                          (.. "(IF " g " THEN 1 ELSE 0)")) " + "))
    (line "Deterministic == \\A k \\in DOMAIN Inputs : Count(Inputs[k]) <= 1")
    (table.insert checks :Deterministic)
    (each [i inv (ipairs m.invariants)]
      (let [id (.. "Inv" i)]
        (line id " == " (expr inv.expr))
        (table.insert checks id)))
    (line "InDomain == s \\in States")
    (table.insert checks :InDomain)
    (line "Induction == s \\in States /\\ choice = 0 /\\ " (conjunction checks))
    (line "====")
    (values (table.concat lines "\n")
            (.. "INIT Init\nNEXT Next\nVIEW Projection\nINVARIANT " (table.concat checks " ") "\n")
            d)))

M

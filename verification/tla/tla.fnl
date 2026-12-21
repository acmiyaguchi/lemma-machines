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

(fn expr [e ?vars]
  (let [args (icollect [_ a (ipairs (or e.args []))] (expr a ?vars))
        [a b] args]
    (case e.op
      :lit (literal e.value)
      :none "<<>>"
      :some (.. "<<" (expr e.arg ?vars) ">>")
      :var (or (?. ?vars e.name) (var-name e.name))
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

(fn shared-fields [variants]
  (let [types {}
        keys []]
    (each [_ i (ipairs variants)]
      (each [_ f (ipairs i.fields)]
        (when (not (. types f.name)) (table.insert keys f.name))
        (tset types f.name f.type)))
    (table.sort keys)
    (values keys types)))

(fn filler [t]
  (case t.kind :bool false :int 0 :option nil :enum (. t.values 1) _ ""))

;; One record per output with the fields of every kind, like the inputs.
(fn output-records [m a]
  (let [(keys types) (shared-fields m.outputs)]
    (tuple (icollect [_ e (ipairs a.emit)]
             (let [own (collect [_ f (ipairs e.fields)] f.field f.value)
                   parts [(.. "tag |-> " (literal e.kind))]]
               (each [_ k (ipairs keys)]
                 (table.insert parts
                   (.. (field k) " |-> "
                       (case (. own k)
                         v (expr v)
                         _ (literal (filler (. types k)) (. types k))))))
               (record parts))))))

(fn property-body [m p]
  (let [vars {:action "act"}]
    (each [_ f (ipairs m.state)]
      (tset vars (.. "pre." f.name) (.. "s." (field f.name)))
      (tset vars (.. "post." f.name) (.. "post." (field f.name))))
    (each [_ o (ipairs (or m.outputs []))]
      (tset vars (.. "emitted." o.kind)
            (.. "Len(SelectSeq(outs, LAMBDA o : o.tag = " (literal o.kind) "))")))
    (.. "(inp.tag = " (literal p.tag) " /\\ " (expr p.condition vars) ") => "
        (expr p.conclusion vars))))

(fn input-records [m d]
  (let [(keys types) (shared-fields m.inputs)]
    (tuple (icollect [_ row (ipairs d.inputs)]
             (let [parts [(.. "tag |-> " (literal row.type))]]
               (each [_ k (ipairs keys)]
                 (let [t (. types k)
                       v (. row k)]
                   (table.insert parts (.. (field k) " |-> "
                                           (literal (if (= v nil) (filler t) v) t)))))
               (record parts))))))

(fn M.model [m bounds ?properties]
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
    (when (< 0 (length (or ?properties [])))
      (line "ActionOf(inp) ==")
      (each [i a (ipairs m.actions)]
        (line "  IF " (. guards i) " THEN " (literal a.name) " ELSE"))
      (line "  \"none\"")
      (line "OutputsOf(inp) ==")
      (when m.outputs
        (each [i a (ipairs m.actions)]
          (line "  IF " (. guards i) " THEN " (output-records m a) " ELSE")))
      (line "  <<>>"))
    ;; State predicates over every accepted input. The view may merge states
    ;; reached by different choices, and a self-loop may leave s and choice
    ;; unchanged, without hiding any judged step.
    (each [i p (ipairs (or ?properties []))]
      (line "OnProp" i "(inp, post, act, outs) == " (property-body m p))
      (line "Prop" i " == \\A k \\in DOMAIN Inputs : Accept(Inputs[k]) => OnProp" i
            "(Inputs[k], Successor(Inputs[k]), ActionOf(Inputs[k]), OutputsOf(Inputs[k]))"))
    (line "InDomain == s \\in States")
    (table.insert checks :InDomain)
    (line "Induction == s \\in States /\\ choice = 0 /\\ " (conjunction checks))
    (line "====")
    (values (table.concat lines "\n")
            (.. "INIT Init\nNEXT Next\nVIEW Projection\nINVARIANT " (table.concat checks " ")
                (table.concat (icollect [i _ (ipairs (or ?properties []))] (.. " Prop" i))) "\n")
            d)))

M

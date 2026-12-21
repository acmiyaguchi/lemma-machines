;; Translate a machine IR (lemma-machines.ir) into a Quint model for the
;; existing spec workflow (verification/quint/scripts/check.fnl and verify.fnl).
;;
;; Quint is a replaceable verification adapter: authors write machines, never
;; Quint. Every name and finite domain below is derived from the IR plus a
;; domain table, so the adapter can change without touching machine sources.
;;
;; The model has two halves:
;;   pure definitions  - initial, one guard g_<action> and one update u_<action>
;;                       per action, successor/actionOf/accepts. M.conformance
;;                       claims the handwritten fixture cases against these.
;;                       A nullary definition is a val (Quint rejects "()").
;;   a state machine   - var s (the machine state) and var last (the action that
;;                       produced it); init chooses parameters from the domain,
;;                       step chooses an accepted input from INPUTS, and a
;;                       state that accepts nothing stutters, so terminal states
;;                       are not reported as deadlocks.
;;
;; Domains (a Fennel table, see examples/turn/domain.fnl):
;;   :params {name values}       values a parameter may take (options add none)
;;   :state  {field [lo hi] | strings}
;;   :input  {field [lo hi] | strings}
;; A state string field also ranges over every literal the machine stores in it.

(local ir (require :lemma-machines.ir))
(local domain (require :verification.domains.domain))

(local M {})

(local RESERVED (collect [_ w (ipairs [:module
                                       :import
                                       :from
                                       :export
                                       :as
                                       :const
                                       :var
                                       :def
                                       :val
                                       :pure
                                       :nondet
                                       :action
                                       :temporal
                                       :assume
                                       :type
                                       :Set
                                       :List
                                       :Rec
                                       :Tup
                                       :not
                                       :and
                                       :or
                                       :iff
                                       :implies
                                       :all
                                       :any
                                       :if
                                       :else
                                       :match
                                       :true
                                       :false
                                       :Int
                                       :Nat
                                       :Bool
                                       :s
                                       :i
                                       :last
                                       :next
                                       :init
                                       :step])]
                  w
                  true))

(fn M.mangle [name]
  "A Quint identifier for a machine name: - becomes _, ? becomes _p, ! _x."
  (let [out (-> name (string.gsub "%-" "_") (string.gsub "%?" "_p")
                (string.gsub "!" "_x"))]
    (when (not (string.match out "^[%a][%w_]*$"))
      (error (.. "cannot translate name " name " to Quint") 0))
    (if (. RESERVED out) (.. out "_") out)))

(fn camel [name]
  (-> (M.mangle name)
      (string.gsub "_(%w)" string.upper)))

(fn base [t]
  (case t.kind
    :int :Int
    :bool :Bool
    :option (.. :Opt (base t.of))
    _ :Str))

(fn qtype [t]
  (case t.kind
    :queue (.. "List[" (qtype t.of) "]")
    :record (.. "{ " (table.concat (icollect [_ f (ipairs t.fields)]
                                     (.. (M.mangle f.name) ": " (qtype f.type))) ", ") " }")
    :int :int
    :bool :bool
    :option (.. :Opt (base t.of))
    _ :str))

(fn call [name args]
  "Apply name to args; a nullary definition is a val, named without parens."
  (if (= 0 (length args)) name
      (.. name "(" (table.concat args ", ") ")")))

(fn definition [qualifier name params ret]
  "The head of a definition with typed params. Quint rejects an empty
   parameter list (QNT000), so a nullary pure def becomes a pure val and a
   nullary action drops its parens; `call` names both without parens."
  (let [ps (if (= 0 (length params)) ""
               (.. "(" (table.concat params ", ") ")"))]
    (if (= qualifier :action) (.. "action " name ps ": " ret)
        (= "" ps) (.. qualifier " val " name ": " ret)
        (.. qualifier " def " name ps ": " ret))))

(fn quote-str [s]
  (when (string.find s "[\"\\\n]")
    (error (.. "unsupported character in string literal " s) 0))
  (.. "\"" s "\""))

(fn lit [v t]
  (if (= t.kind :queue)
      (.. "[" (table.concat (icollect [_ x (ipairs v)] (lit x t.of)) ", ") "]")
      (= t.kind :record)
      (.. "{ " (table.concat (icollect [_ f (ipairs t.fields)]
                               (.. (M.mangle f.name) ": " (lit (. v f.name) f.type))) ", ") " }")
      (= v nil) (.. :None (base t.of))
      (= t.kind :option) (.. :Some (base t.of) "(" (lit v t.of) ")")
      (= :string (type v)) (quote-str v)
      (tostring v)))

(var named {})
(var expr nil)
(var root nil)
(var fresh 0)

(fn find [e args]
  "The first match by a fold, which every backend of Quint supports."
  (set fresh (+ fresh 1))
  (let [n fresh
        item (.. "item__" n)
        found (.. "found__" n)
        of (. e.args 1 :type :of)
        vars (collect [i p (ipairs e.params)] p.name (. args (+ i 1)))]
    (if (= of.kind :record)
        (each [_ f (ipairs of.fields)] (tset vars (.. e.item "." f.name) (.. item "." (M.mangle f.name))))
        (tset vars e.item item))
    (.. "(" (. args 1) ".foldl({ next: 1, at: 0 }, (" found ", " item ") => { next: " found
        ".next + 1, at: if (" found ".at == 0 and " (root e.body vars) ") " found ".next else "
        found ".at }).at)")))

(fn item [e args]
  (set fresh (+ fresh 1))
  (let [q (.. "queue__" fresh)
        k (.. "index__" fresh)
        value (.. q "[" k " - 1]" (if e.field (.. "." (M.mangle e.field)) ""))
        of (. e.args 1 :type :of)
        t (if e.field (accumulate [t nil _ f (ipairs of.fields)] (if (= f.name e.field) f.type t)) of)]
    (.. "{ val " q " = " (. args 1) "  val " k " = " (. args 2) "  if (1 <= " k " and " k " <= "
        q ".length()) " (if (= t.kind :option) value (.. :Some (base e.type.of) "(" value ")"))
        " else None" (base e.type.of) " }")))

(fn compute [e vars]
  (fn args []
    (icollect [_ a (ipairs e.args)] (expr a vars)))

  (case e.op
    :lit (lit e.value e.type)
    :none (.. :None (base e.type.of))
    :some (.. :Some (base e.type.of) "(" (expr e.arg vars) ")")
    :state (.. "s." (M.mangle e.field))
    :input (.. "i." (M.mangle e.field))
    :var (or (. vars e.name) (M.mangle e.name))
    :and (.. "(" (table.concat (args) " and ") ")")
    :or (.. "(" (table.concat (args) " or ") ")")
    :not (.. "not(" (. (args) 1) ")")
    "=" (let [[a b] (args)] (.. "(" a " == " b ")"))
    :not= (let [[a b] (args)] (.. "(" a " != " b ")"))
    :default (let [[o d] (args)]
               (.. :dflt (base (. e.args 1 :type :of)) "(" o ", " d ")"))
    :some? (.. :isSome (base (. e.args 1 :type :of)) "(" (. (args) 1) ")")
    :call (call (.. "h_" (M.mangle e.name)) (args))
    :queue "[]"
    :length (.. (. (args) 1) ".length()")
    :remove (.. "queueRemove(" (table.concat (args) ", ") ")")
    :push (let [xs (args)
                of e.type.of]
            (.. (. xs 1) ".append("
                (if (= of.kind :record)
                    (.. "{ " (table.concat (icollect [i f (ipairs of.fields)]
                                             (.. (M.mangle f.name) ": " (. xs (+ i 1)))) ", ") " }")
                    (. xs 2)) ")"))
    :item (item e (args))
    :find (find e (args))
    :if (let [parts (args)
              out ["("]]
          (for [i 1 (- (length parts) 1) 2]
            (table.insert out (.. "if (" (. parts i) ") " (. parts (+ i 1))
                                  " else ")))
          (table.insert out (. parts (length parts)))
          (table.insert out ")")
          (table.concat out))
    op (let [[a b] (args)] (.. "(" a " " op " " b ")"))))

(set expr (fn [e vars] (or (. named e) (compute e vars))))

(set root (fn [e vars]
  "A whole expression, naming each value it uses more than once."
  (let [order (ir.shared [e])
        outer named
        prefix (.. "shared__" (if (next outer) (do (set fresh (+ fresh 1)) (.. fresh "_")) ""))]
    (if (= 0 (length order)) (expr e vars)
        (let [out ["{"]]
          (set named {})
          (each [k x (ipairs order)]
            (table.insert out (.. "val " prefix k " = " (compute x vars)))
            (tset named x (.. prefix k)))
          (table.insert out (expr e vars))
          (table.insert out "}")
          (set named outer)
          (table.concat out "  "))))))

(fn option-types [m]
  "Option payload bases used anywhere in declarations."
  (let [seen {}]
    (fn note [t]
      (case t.kind
        :option (tset seen (base t.of) true)
        ;; Reading an item that may not be there gives an option.
        :record (each [_ f (ipairs t.fields)] (note f.type) (note {:kind :option :of f.type}))
        :queue (if (= t.of.kind :record) (note t.of) (note {:kind :option :of t.of}))))

    (each [_ f (ipairs m.state)] (note f.type))
    (each [_ i (ipairs m.inputs)]
      (each [_ f (ipairs i.fields)] (note f.type)))
    (each [_ o (ipairs (or m.outputs []))]
      (each [_ f (ipairs o.fields)] (note f.type)))
    (each [_ p (ipairs m.params)] (note p.type))
    (each [_ h (ipairs m.helpers)]
      (note h.type)
      (each [_ p (ipairs h.params)] (note p.type)))
    (doto (icollect [k (pairs seen)] k)
      (table.sort))))

(fn zero [t]
  "The canonical filler for an input field another input kind does not use."
  (case t.kind
    :int "0"
    :bool "false"
    :option (.. :None (base t.of))
    :enum (quote-str (. t.values 1))
    :queue "[]"
    _ "\"\""))

(fn domain-values [t spec what]
  "Quint literals for every value of type t a check may use."
  (let [core (case t.kind
               :bool [:false :true]
               :enum (icollect [_ v (ipairs t.values)] (quote-str v))
               :int (let [[lo hi] (or spec
                                      (error (.. what
                                                 " needs an [lo hi] domain")
                                             0))]
                      (fcollect [n lo hi] (tostring n)))
               :str (icollect [_ v (ipairs (or spec
                                               (error (.. what
                                                          " needs a string domain")
                                                      0)))]
                      (quote-str v))
               :option (domain-values t.of spec what))]
    (if (= t.kind :option)
        (let [out [(.. :None (base t.of))]]
          (each [_ v (ipairs core)]
            (table.insert out (.. :Some (base t.of) "(" v ")")))
          out)
        core)))

(fn merged-strings [extra literals]
  (let [seen {}
        out []]
    (each [_ v (ipairs (or extra []))]
      (when (not (. seen v)) (tset seen v true) (table.insert out v)))
    (each [_ v (ipairs literals)]
      (when (not (. seen v)) (tset seen v true) (table.insert out v)))
    (table.sort out)
    out))

(fn product [lists]
  "Every combination of one element from each list, in order."
  (var out [[]])
  (each [_ xs (ipairs lists)]
    (let [next []]
      (each [_ prefix (ipairs out)]
        (each [_ x (ipairs xs)]
          (let [row [(table.unpack prefix)]]
            (table.insert row x)
            (table.insert next row))))
      (set out next)))
  out)

(fn input-shape [variants]
  "Field names (sorted) and types of the one record all kinds share."
  (let [types {}
        order []]
    (each [_ i (ipairs variants)]
      (each [_ f (ipairs i.fields)]
        (when (not (. types f.name))
          (table.insert order f.name))
        (tset types f.name f.type)))
    (table.sort order)
    (values order types)))

(fn M.state-literal [m s]
  "A Lua state table as a Quint State literal, for conformance claims."
  (.. "{ " (table.concat (icollect [_ f (ipairs m.state)]
                           (let [v (. s f.name)]
                             (when (and (= v nil) (not= f.type.kind :option))
                               (error (.. "state field " f.name " is absent") 0))
                             (.. (M.mangle f.name) ": " (lit v f.type))))
                         ", ") " }"))

(fn variant-literal [variants what input]
  (let [(order types) (input-shape variants)
        kind (accumulate [k nil _ i (ipairs variants)]
               (or k (and (= i.kind input.type) i)))
        own (collect [_ f (ipairs (or (and kind kind.fields) []))]
              f.name
              true)]
    (when (not kind)
      (error (.. "undeclared " what " " (tostring input.type)) 0))
    (.. "{ tag: " (quote-str input.type)
        (table.concat (icollect [_ n (ipairs order)]
                        (.. ", " (M.mangle n) ": "
                            (if (. own n)
                                (let [t (. types n)
                                      v (. input n)]
                                  (if (and (= v nil) (not= t.kind :option))
                                      (zero t)
                                      (lit v t)))
                                (zero (. types n)))))) " }")))

(fn M.input-literal [m input]
  "A Lua input table as a Quint Input literal."
  (variant-literal m.inputs :input input))

(fn M.output-literals [m outputs]
  "A list of Lua output tables as a Quint List[Output] literal."
  (.. "[" (table.concat (icollect [_ o (ipairs outputs)]
                          (variant-literal m.outputs :output o)) ", ") "]"))

(fn M.param-literals [m args]
  "Lua init arguments as Quint literals in parameter order; a missing
   trailing argument is an absent option."
  (icollect [k p (ipairs m.params)]
    (let [v (. args k)]
      (when (and (= v nil) (not= p.type.kind :option))
        (error (.. "parameter " p.name " is absent") 0))
      (lit v p.type))))

(fn M.expectation [m c]
  "A Quint boolean claiming fixture case c (verification/fixtures/runner.fnl)
   of the model's pure definitions: initOk and initial for an initialization;
   the enabled guards, enabledCount, actionOf and successor for a transition."
  (if (not= nil c.init)
      (let [args (M.param-literals m c.init)]
        (if (not= nil c.raises) (.. "not(" (call :initOk args) ")")
            (.. "and { " (call :initOk args) ", " (call :initial args)
                " == " (M.state-literal m c.post) " }")))
      (let [s (M.state-literal m c.pre)
            i (M.input-literal m c.input)
            on (.. "(" s ", " i ")")
            enabled (if (= :table (type c.enabled)) c.enabled
                        (error (.. "case " c.id " has no enabled list") 0))
            parts (icollect [_ a (ipairs enabled)] (.. "g_" (M.mangle a) on))]
        (when (and (not= nil c.raises) (< 0 (length enabled)))
          (error (.. "case " c.id " raises from an enabled action") 0))
        (table.insert parts (.. "enabledCount" on " == " (length enabled)))
        (table.insert parts (.. "actionOf" on " == "
                                (quote-str (or (. enabled 1) :none))))
        (when (not= nil c.post)
          (table.insert parts
                        (.. "successor" on " == " (M.state-literal m c.post)))
          (when m.outputs
            (table.insert parts (.. "outputsOf" on " == "
                                    (M.output-literals m (assert c.outputs c.id))))))
        (.. "and { " (table.concat parts ", ") " }"))))

(fn M.conformance [m cases]
  "Quint module `conform`, importing the model from ./model.qnt, with one
   val per case, `conformance` (all of them) and `conformanceNegative` (the
   first one negated), a control that must be reported violated."
  (let [out [(.. "// Generated by verification.quint.quint from fixture cases. Do not edit.")
             "module conform {"
             (.. "  import " (camel m.name) ".* from \"./model\"")]
        names []]
    (each [k c (ipairs cases)]
      (table.insert out (.. "  // " c.id))
      (table.insert out (.. "  val expect_" k " = " (M.expectation m c)))
      (table.insert names (.. "expect_" k)))
    (when (= 0 (length cases))
      (error "no fixture cases to check" 0))
    (table.insert out (.. "  val conformance = and { "
                          (table.concat names ", ") " }"))
    (table.insert out "  val conformanceNegative = not(expect_1)")
    (table.insert out "}")
    (.. (table.concat out "\n") "\n")))

(fn output-list [a records]
  "The records of an action's emissions, dropping those whose condition fails."
  (if (accumulate [fixed true _ e (ipairs a.emit)] (and fixed (not e.when)))
      (.. "[" (table.concat records ", ") "]")
      (accumulate [out nil k e (ipairs a.emit)]
        (let [r (. records k)
              one (if e.when (.. "(if (" (root e.when {}) ") [" r "] else [])") (.. "[" r "]"))]
          (if out (.. out ".concat(" one ")") one)))))

(fn M.property-name [p] (.. "prop_" (M.mangle p.name)))

(fn property-body [m p]
  "Property p over one accepted step: s and i, then post, act and outs."
  (let [vars {:action "act"}]
    (each [_ f (ipairs m.state)]
      (tset vars (.. "pre." f.name) (.. "s." (M.mangle f.name)))
      (tset vars (.. "post." f.name) (.. "post." (M.mangle f.name))))
    (each [_ o (ipairs (or m.outputs []))]
      (tset vars (.. "emitted." o.kind)
            (.. "outs.select(o => o.tag == " (quote-str o.kind) ").length()")))
    (.. "(i.tag == " (quote-str p.tag) " and " (root p.condition vars) ") implies "
        (root p.conclusion vars))))

(fn M.model [m domains ?source ?properties]
  "Quint text for machine m, checked over `domains`. ?properties are transition
   properties (verification/spec/parse.fnl) judged on every accepted input."
  (set fresh 0)
  (let [module-name (camel m.name)
        names {}
        out []]
    (fn line [...]
      (table.insert out (table.concat [...])))

    (fn unique! [name what]
      (let [q (M.mangle name)]
        (when (and (. names q) (not= (. names q) name))
          (error (.. what " " name " and " (. names q) " both translate to " q)
                 0))
        (tset names q name)
        q))

    (each [_ f (ipairs m.state)] (unique! f.name "state field"))
    (let [(input-order input-fields) (input-shape m.inputs)
          (output-order output-fields) (input-shape (or m.outputs []))]
      (line "// Generated from " (or ?source m.name)
            " by verification.quint.quint. Do not edit.")
      (line "module " module-name " {")
      (each [_ b (ipairs (option-types m))]
        (let [payload (case b :Int :int :Bool :bool _ :str)]
          (line "  type Opt" b " = Some" b "(" payload ") | None" b)
          (line "  pure def isSome" b "(o: Opt" b "): bool = match o { | Some"
                b "(_) => true | None" b " => false }")
          (line "  pure def dflt" b "(o: Opt" b ", d: " payload "): " payload
                " = match o { | Some" b "(x) => x | None" b " => d }")))
      (line "  type State = { "
            (table.concat (icollect [_ f (ipairs m.state)]
                            (.. (M.mangle f.name) ": " (qtype f.type)))
                          ", ") " }")
      (line "  type Input = { tag: str"
            (table.concat (icollect [_ n (ipairs input-order)]
                            (.. ", " (unique! n "input field") ": "
                                (qtype (. input-fields n))))) " }")
      (when m.outputs
        (line "  type Output = { tag: str"
              (table.concat (icollect [_ n (ipairs output-order)]
                              (.. ", " (M.mangle n) ": " (qtype (. output-fields n)))))
              " }"))
      (when (ir.queues? m)
        (line "  pure def queueRemove(q: List[a], k: int): List[a] = "
              "q.foldl({ next: 1, out: [] }, (acc, x) => { next: acc.next + 1, "
              "out: if (acc.next == k) acc.out else acc.out.append(x) }).out"))
      (line "")
      (each [_ h (ipairs m.helpers)]
        (line "  "
              (definition :pure (.. "h_" (M.mangle h.name))
                          (icollect [_ p (ipairs h.params)]
                            (.. (M.mangle p.name) ": " (qtype p.type)))
                          (qtype h.type)) " = " (root h.body {})))
      (let [params (icollect [_ p (ipairs m.params)]
                     (.. (M.mangle p.name) ": " (qtype p.type)))
            given (collect [_ f (ipairs m.init.fields)] f.field f.value)]
        (line "  " (definition :pure :initOk params :bool) " = "
              (if (= 0 (length m.init.requires)) "true"
                  (.. "and { "
                      (table.concat (icollect [_ r (ipairs m.init.requires)]
                                      (root r {}))
                                    ", ") " }")))
        (line "  " (definition :pure :initial params :State) " = { "
              (table.concat (icollect [_ f (ipairs m.state)]
                              (.. (M.mangle f.name) ": "
                                  (case (. given f.name)
                                    v (root v {})
                                    _ (.. :None (base f.type.of)))))
                            ", ") " }"))
      (each [_ a (ipairs m.actions)]
        (let [n (unique! a.name :action)]
          (line "  // " a.name " (" a.at ")")
          (line "  pure def g_" n "(s: State, i: Input): bool = (i.tag == "
                (quote-str a.input) " and " (root a.guard {}) ")")
          (line "  pure def u_" n "(s: State, i: Input): State = "
                (if (= 0 (length a.update)) "s"
                    (.. "{ ...s, "
                        (table.concat (icollect [_ f (ipairs a.update)]
                                        (.. (M.mangle f.field) ": "
                                            (root f.value {})))
                                      ", ") " }")))
          (when m.outputs
            (line "  pure def o_" n "(s: State, i: Input): List[Output] = "
                  (output-list a
                    (icollect [_ e (ipairs a.emit)]
                      (let [own (collect [_ f (ipairs e.fields)] f.field f.value)]
                        (.. "{ tag: " (quote-str e.kind)
                            (table.concat
                              (icollect [_ name (ipairs output-order)]
                                (.. ", " (M.mangle name) ": "
                                    (case (. own name)
                                      v (root v {})
                                      _ (zero (. output-fields name))))))
                            " }"))))))))

      (fn chain [f ?else]
        (.. (table.concat (icollect [_ a (ipairs m.actions)]
                            (.. "if (g_" (M.mangle a.name) "(s, i)) " (f a)
                                " else ")) "") ?else))

      (line "  pure def accepts(s: State, i: Input): bool = or { "
            (table.concat (icollect [_ a (ipairs m.actions)]
                            (.. "g_" (M.mangle a.name) "(s, i)"))
                          ", ") " }")
      (line "  pure def enabledCount(s: State, i: Input): int = "
            (table.concat (icollect [_ a (ipairs m.actions)]
                            (.. "(if (g_" (M.mangle a.name) "(s, i)) 1 else 0)"))
                          " + "))
      (line "  pure def successor(s: State, i: Input): State = "
            (chain #(.. "u_" (M.mangle $.name) "(s, i)") "s"))
      (line "  pure def actionOf(s: State, i: Input): str = "
            (chain #(quote-str $.name) "\"none\""))
      (when m.outputs
        (line "  pure def outputsOf(s: State, i: Input): List[Output] = "
              (chain #(.. "o_" (M.mangle $.name) "(s, i)") "[]")))
      (line "")
      (line "  // Finite check domain.")
      (each [_ p (ipairs m.params)]
        (let [vals (. (or domains.params {}) p.name)]
          (when (not vals)
            (error (.. "parameter " p.name " needs a domain") 0))
          (line "  pure val P_" (M.mangle p.name) ": Set[" (qtype p.type)
                "] = Set(" (table.concat (let [ls (icollect [_ v (ipairs vals)]
                                                   (lit v
                                                        (if (= p.type.kind
                                                               :option)
                                                            p.type.of
                                                            p.type)))]
                                          (when (= p.type.kind :option)
                                            (table.insert ls 1
                                                          (.. :None
                                                              (base p.type.of)))
                                            (for [k 2 (length ls)]
                                              (tset ls k
                                                    (.. :Some (base p.type.of)
                                                        "(" (. ls k) ")"))))
                                          ls)
                                        ", ") ")")))
      (let [inputs []]
        (each [_ i (ipairs m.inputs)]
          (let [own (collect [_ f (ipairs i.fields)] f.name f.type)
                cols (icollect [_ f (ipairs i.fields)]
                       (domain-values f.type (ir.field-bound domains.input f)
                                      (.. "input field " f.name)))]
            (each [_ row (ipairs (product cols))]
              (let [vals (collect [k f (ipairs i.fields)] f.name (. row k))]
                (table.insert inputs
                              (.. "{ tag: " (quote-str i.kind)
                                  (table.concat (icollect [_ n (ipairs input-order)]
                                                  (.. ", " (M.mangle n) ": "
                                                      (if (. own n) (. vals n)
                                                          (zero (. input-fields
                                                                   n))))))
                                  " }"))))))
        (line "  pure val INPUTS: Set[Input] = Set(\n    "
              (table.concat inputs ",\n    ") ")"))
      ;; One value set per field. Apalache would enumerate their product, so
      ;; the model never builds the set of all typed states.
      (local queues {})
      (each [_ f (ipairs m.state)]
        (when (= f.type.kind :queue)
          ;; Bound a queue by its length and its items, without listing queues.
          (let [(lo hi fields) (domain.queue-bounds f.type (ir.field-bound domains.state f) f.name)
                record? (= f.type.of.kind :record)
                name (M.mangle f.name)]
            (each [_ x (ipairs fields)]
              (line "  pure val S_" name "_" (M.mangle x.name) ": Set[" (qtype x.type) "] = Set("
                    (table.concat (domain-values x.type x.spec (.. f.name "." x.name)) ", ") ")"))
            (line "  pure def in_" name "(q: " (qtype f.type) "): bool = and { " lo
                  " <= q.length(), q.length() <= " hi ", q.indices().forall(k => and { "
                  (table.concat (icollect [_ x (ipairs fields)]
                                  (.. "q[k]" (if record? (.. "." (M.mangle x.name)) "") ".in(S_" name "_"
                                      (M.mangle x.name) ")")) ", ") " }) }")
            (tset queues f.name {: lo : hi : fields : record? : name}))))
      (each [_ f (ipairs m.state)]
       (when (not= f.type.kind :queue)
        (let [spec (ir.field-bound domains.state f)
              t (if (= f.type.kind :option) f.type.of f.type)
              spec (if (= t.kind :str)
                       (merged-strings spec (ir.string-literals m f.name))
                       spec)]
          (line "  pure val S_" (M.mangle f.name) ": Set[" (qtype f.type) "] = Set("
                (table.concat (domain-values f.type spec (.. "state field " f.name))
                              ", ") ")"))))
      (line "  pure val LAST: Set[str] = Set(\"init\", \"stutter\", "
            (table.concat (icollect [_ a (ipairs m.actions)] (quote-str a.name))
                          ", ") ")")
      (line "")
      (line "  var s: State")
      (line "  var last: str")
      (line "")
      (let [ps (icollect [_ p (ipairs m.params)] (M.mangle p.name))]
        (line "  "
              (definition :action :initWith
                          (icollect [_ p (ipairs m.params)]
                            (.. (M.mangle p.name) ": " (qtype p.type)))
                          :bool) " = all { " (call :initOk ps) ", s' = "
              (call :initial ps) ", last' = \"init\" }")
        (line "  action init = {")
        (each [_ p (ipairs ps)]
          (line "    nondet " p " = P_" p ".oneOf()"))
        (line "    " (call :initWith ps))
        (line "  }"))
      (line "  action doInput(i: Input): bool = all { accepts(s, i), s' = successor(s, i), last' = actionOf(s, i) }")
      (line "  action step = if (INPUTS.exists(x => accepts(s, x))) {")
      (line "    nondet i = INPUTS.filter(x => accepts(s, x)).oneOf()")
      (line "    doInput(i)")
      (line "  } else all { s' = s, last' = \"stutter\" }")
      (line "")
      (line "  // Invariants from the machine source, and determinism.")
      (line "  pure def isDeterministic(s: State): bool = INPUTS.forall(x => enabledCount(s, x) <= 1)")
      (line "  val deterministic = isDeterministic(s)")
      (each [_ inv (ipairs m.invariants)]
        (let [n (unique! inv.name :invariant)]
          (line "  pure def is_" n "(s: State): bool = " (root inv.expr {}))
          (line "  val inv_" n " = is_" n "(s)")))
      (line "  val allInvariants = and { deterministic"
            (table.concat (icollect [_ inv (ipairs m.invariants)]
                            (.. ", inv_" (M.mangle inv.name)))) " }")
      (when (< 0 (length (or ?properties [])))
        (line "")
        (line "  // Companion properties of every accepted step. Outputs belong to the")
        (line "  // step, so a self-loop that emits is judged like any other step."))
      (each [_ p (ipairs (or ?properties []))]
        (let [n (M.property-name p)
              outs (if m.outputs ", outs: List[Output]" "")
              arg (if m.outputs ", outputsOf(s, i)" "")]
          (line "  pure def on_" n "(s: State, i: Input, post: State, act: str" outs
                "): bool = " (property-body m p))
          (line "  val " n " = INPUTS.forall(i => accepts(s, i) implies on_" n
                "(s, i, successor(s, i), actionOf(s, i)" arg "))")))
      (line "")
      (line "  // Induction: start from any typed state that satisfies the invariants.")
      (line "  val inductiveInv = and { "
            ;; A step may leave a domain with stop-outside, but not break a law.
            (table.concat (icollect [_ f (ipairs (if domains.stop-outside [] m.state))]
                            (if (. queues f.name)
                                (.. "in_" (M.mangle f.name) "(s." (M.mangle f.name) "), ")
                                (.. "s." (M.mangle f.name) ".in(S_" (M.mangle f.name) "), "))))
            "last.in(LAST), allInvariants }")
      (line "  action inductiveStart = {")
      (each [k f (ipairs m.state)]
        (case (. queues f.name)
          q (do
              (for [n 1 q.hi]
                (each [j x (ipairs q.fields)]
                  (line "    nondet x" k "_" n "_" j " = S_" q.name "_" (M.mangle x.name) ".oneOf()")))
              (line "    nondet x" k "_size = " q.lo ".to(" q.hi ").oneOf()"))
          _ (line "    nondet x" k " = S_" (M.mangle f.name) ".oneOf()")))
      (line "    nondet x0 = LAST.oneOf()")
      (each [k f (ipairs m.state)]
        (case (. queues f.name)
          q (line "    val x" k ": " (qtype f.type) " = ["
                  (table.concat (fcollect [n 1 q.hi]
                    (if q.record?
                        (.. "{ " (table.concat (icollect [j x (ipairs q.fields)]
                                                 (.. (M.mangle x.name) ": x" k "_" n "_" j)) ", ") " }")
                        (.. "x" k "_" n "_1"))) ", ") "].slice(0, x" k "_size)")))
      (line "    val start: State = { "
            (table.concat (icollect [k f (ipairs m.state)] (.. (M.mangle f.name) ": x" k)) ", ") " }")
      (line "    all { isDeterministic(start)"
            (table.concat (icollect [_ inv (ipairs m.invariants)]
                            (.. ", is_" (M.mangle inv.name) "(start)")))
            ", s' = start, last' = x0 }")
      (line "  }")
      (line "}")
      (table.concat out "\n"))))

(fn M.checks [m ?properties]
  "checks.tsv rows: every invariant must hold in simulation."
  (let [main (camel m.name)
        rows ["# main\tinvariant\texpect (holds|violated)\tissues (violated rows)"
              (.. main "\tdeterministic\tholds")]]
    (each [_ inv (ipairs m.invariants)]
      (table.insert rows (.. main "\tinv_" (M.mangle inv.name) "\tholds")))
    (table.insert rows (.. main "\tallInvariants\tholds"))
    (each [_ p (ipairs (or ?properties []))]
      (table.insert rows (.. main "\t" (M.property-name p) "\tholds")))
    (.. (table.concat rows "\n") "\n")))

(fn M.verify [m steps ?properties]
  "verify.tsv rows: induction over every typed state in the domain, plus a bounded
   check from the initial states."
  (let [main (camel m.name)]
    (.. "# main\tinvariants\tmode\tsteps\tseconds\twhy\n" main
        "\tinductiveInv inductiveStart\tinductive\t1\t300\tInduction over every typed state in the finite domain: the invariants hold at any depth.\n"
        main "\tallInvariants"
        (table.concat (icollect [_ p (ipairs (or ?properties []))]
                        (.. " " (M.property-name p))))
        "\tbounded\t" steps
        "\t300\tEvery behavior from every initial parameter choice up to this depth.\n")))

(set M.camel camel)

M

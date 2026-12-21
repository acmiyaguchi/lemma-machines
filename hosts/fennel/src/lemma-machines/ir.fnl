;; Elaborate a restricted Fennel machine definition into the normalized,
;; backend-independent guarded-transition IR of docs/machine-language.md.
;;
;; Pure: no I/O and no dependency on the fennel module, so the defmachine macro
;; (inside the compiler sandbox) and standalone tooling share one checker.
;; Callers pass the AST predicates their environment provides:
;;   {: sym? : list? : sequence?}
;;
;; Forms are validated *before* macro expansion against a closed set of
;; operations, so a nested macro, call or special form never runs: it is
;; rejected with its source location.

(local M {})

;; ----- Types ----------------------------------------------------------------

(local INT {:kind :int})
(local BOOL {:kind :bool})
(local STR {:kind :str})
(local NONE {:kind :none})

(fn sorted-unique [xs]
  (let [seen {}
        out []]
    (each [_ x (ipairs xs)]
      (when (not (. seen x))
        (tset seen x true)
        (table.insert out x)))
    (table.sort out)
    out))

(fn enum [vals] {:kind :enum :values (sorted-unique vals)})
(fn strlit [value] {:kind :strlit : value})
(fn option [t] {:kind :option :of t})

(fn member? [xs x]
  (accumulate [found false _ y (ipairs xs)] (or found (= x y))))

(fn M.type-string [t]
  (case t.kind
    :enum (.. "(enum " (table.concat (icollect [_ v (ipairs t.values)]
                                       (.. ":" v))
                                     " ") ")")
    :option (.. "(option " (M.type-string t.of) ")")
    :strlit (string.format "%q" t.value)
    k k))

(fn same? [a b]
  (= (M.type-string a) (M.type-string b)))

(fn stringy? [t]
  (or (= t.kind :str) (= t.kind :enum) (= t.kind :strlit)))

(fn str-values [t]
  (case t.kind
    :strlit [t.value]
    :enum t.values))

(fn join [a b]
  "The least type covering a and b, or nil when they are unrelated."
  (if (same? a b) a (and (= a.kind :none) (= b.kind :none)) NONE
      (= a.kind :none) (if (= b.kind :option) b (option b)) (= b.kind :none)
      (if (= a.kind :option) a (option a))
      (and (= a.kind :option) (= b.kind :option))
      (case (join a.of b.of) t (option t)) (= a.kind :option)
      (case (join a.of b) t (option t)) (= b.kind :option)
      (case (join a b.of) t (option t)) (and (stringy? a) (stringy? b))
      (if (or (= a.kind :str) (= b.kind :str)) STR
          (let [vs []]
            (each [_ v (ipairs (str-values a))]
              (table.insert vs v))
            (each [_ v (ipairs (str-values b))]
              (table.insert vs v))
            (enum vs))) nil))

(fn assignable? [target t]
  "Whether a value of type t may be stored where target is declared. A value
   is coerced into an option; a string literal must belong to an enum."
  (case [target.kind t.kind]
    [:option :none] true
    [:option :option] (assignable? target.of t.of)
    [:option _] (assignable? target.of t)
    [:str k] (stringy? t)
    [:enum :strlit] (member? target.values t.value)
    [:enum :enum] (accumulate [ok true _ v (ipairs t.values)]
                    (and ok (member? target.values v)))
    _ (same? target t)))

;; ----- Diagnostics ----------------------------------------------------------

(fn at [node ?outer]
  "file:line of node, else of the enclosing form (a node or a location)."
  (if (and (= :table (type node)) node.line)
      (.. (or node.filename "?") ":" node.line)
      (= :string (type ?outer))
      ?outer
      (and (= :table (type ?outer)) ?outer.line)
      (.. (or ?outer.filename "?") ":" ?outer.line)
      "?"))

(fn fail [where msg]
  (error (.. where ": " msg) 0))

;; ----- Expressions ----------------------------------------------------------

(local COMPARE {:< true :<= true :> true :>= true})

(fn M.new [preds]
  (let [{: sym? : list? : sequence?} preds
        api {}]
    (fn record? [x]
      (and (= :table (type x)) (not (sym? x)) (not (list? x))
           (not (sequence? x))))

    (fn sym-name [x where what]
      (when (not (sym? x))
        (fail where (.. what " must be a symbol")))
      (tostring x))

    (fn kv-pairs [tbl]
      "Key/value pairs of a table literal sorted by key; keys must be strings."
      (let [keys []]
        (each [k (pairs tbl)]
          (when (not= :string (type k))
            (fail (at tbl) (.. "record keys must be keywords, got "
                               (tostring k))))
          (table.insert keys k))
        (table.sort keys)
        (icollect [_ k (ipairs keys)] [k (. tbl k)])))

    (fn coerce [node target where what]
      "Check node fits target and make option construction explicit."
      (when (not (assignable? target node.type))
        (fail where (.. what " expects " (M.type-string target) ", got "
                        (M.type-string node.type))))
      (if (and (= target.kind :option) (= node.type.kind :none))
          {:op :none :type target :at node.at}
          (and (= target.kind :option) (not= node.type.kind :option))
          {:op :some :arg node :type target :at node.at}
          node))

    (var elab nil)

    (fn args-of [form env where]
      (fcollect [i 2 (length form)]
        (elab (. form i) env where)))

    (fn expect [node t where what]
      (when (not (same? node.type t))
        (fail where (.. what " expects " (M.type-string t) ", got "
                        (M.type-string node.type))))
      node)

    (fn comparison [op a b where]
      (let [t (join a.type b.type)]
        (when (or (not t) (= t.kind :none))
          (fail where (.. "cannot compare " (M.type-string a.type) " with "
                          (M.type-string b.type))))
        ;; A literal outside an enum can never be equal: almost always a typo.
        (each [_ [x y] (ipairs [[a b] [b a]])]
          (let [xt (if (= x.type.kind :option) x.type.of x.type)]
            (when (and (= xt.kind :enum) (= y.type.kind :strlit)
                       (not (member? xt.values y.type.value)))
              (fail where
                    (string.format "%q is not one of %s" y.type.value
                                   (M.type-string xt))))))
        {: op
         :args [(coerce a t where op) (coerce b t where op)]
         :type BOOL
         :at where}))

    (fn resolve [x env where]
      (let [name (tostring x)
            (root field) (string.match name "^([^.]+)%.([^.]+)$")]
        (if (= name :nil) {:op :none :type NONE :at where}
            (and env.lets (. env.lets name)) (. env.lets name)
            (and env.observation (. env.vars name))
            {:op :var : name :type (. env.vars name) :at where}
            root
            (case root
              :state (let [t (and env.state (. env.state field))]
                       (when (not env.state)
                         (fail where "state is not available here"))
                       (when (not t)
                         (fail where (.. "undeclared state field " field)))
                       {:op :state : field :type t :at where})
              :input (let [t (and env.input (. env.input field))]
                       (when (not env.input)
                         (fail where "input is not available here"))
                       (when (not t)
                         (fail where
                               (.. "input " env.kind " has no field " field)))
                       {:op :input : field :type t :at where})
              _ (fail where (.. "unknown name " name)))
            (case (. env.vars name)
              t {:op :var : name :type t :at where}
              _ (fail where (.. "unknown name " name))))))

    ;; A let name stands for its elaborated definition, so a definition keeps
    ;; the scope it was written in and nothing can capture its names. It is
    ;; evaluated where the name is used, and not at all when it is unused.
    (fn bind [seq env where]
      "env extended with the [name expr ...] bindings of a let, in order."
      (when (not (sequence? seq))
        (fail where "let bindings must be a [name value ...] sequence"))
      (when (or (= 0 (length seq)) (not= 0 (% (length seq) 2)))
        (fail where "let bindings come in name/value pairs"))
      (let [lets (collect [k v (pairs (or env.lets {}))] k v)
            inner (collect [k v (pairs env)] k v)]
        (set inner.lets lets)
        (for [i 1 (length seq) 2]
          (let [name (sym-name (. seq i) where "let name")]
            (when (or (= name :nil) (string.find name "[.&]"))
              (fail where (.. "let cannot bind " name)))
            (tset lets name (elab (. seq (+ i 1)) inner where))))
        inner))

    (set elab
         (fn [x env outer]
           (let [where (at x outer)]
             (case (type x)
               :boolean {:op :lit :value x :type BOOL :at where}
               :string {:op :lit :value x :type (strlit x) :at where}
               :number (do
                         (when (not= (math.type x) :integer)
                           (fail where "only integers are supported"))
                         {:op :lit :value x :type INT :at where})
               :table (if (sym? x) (resolve x env where) (list? x)
                          (let [head (. x 1)
                                op (and (sym? head) (tostring head))
                                n (- (length x) 1)]
                            (when (not op)
                              (fail where "call head must be a symbol"))
                            (if (or (= op :and) (= op :or))
                                (do
                                  (when (< n 2)
                                    (fail where
                                          (.. op " needs at least two operands")))
                                  {: op
                                   :args (icollect [_ a (ipairs (args-of x env
                                                                         where))]
                                           (expect a BOOL where op))
                                   :type BOOL
                                   :at where})
                                (= op :not)
                                (do
                                  (when (not= n 1)
                                    (fail where "not takes one operand"))
                                  {: op
                                   :args [(expect (elab (. x 2) env where) BOOL
                                                  where op)]
                                   :type BOOL
                                   :at where})
                                (or (= op "=") (= op :not=))
                                (do
                                  (when (not= n 2)
                                    (fail where (.. op " takes two operands")))
                                  (comparison op (elab (. x 2) env where)
                                              (elab (. x 3) env where) where))
                                (. COMPARE op)
                                (do
                                  (when (not= n 2)
                                    (fail where (.. op " takes two operands")))
                                  {: op
                                   :args (icollect [_ a (ipairs (args-of x env
                                                                         where))]
                                           (expect a INT where op))
                                   :type BOOL
                                   :at where})
                                (or (= op "+") (= op "-"))
                                (do
                                  (when (not= n 2)
                                    (fail where (.. op " takes two operands")))
                                  {: op
                                   :args (icollect [_ a (ipairs (args-of x env
                                                                         where))]
                                           (expect a INT where op))
                                   :type INT
                                   :at where})
                                (= op :if)
                                (do
                                  (when (or (< n 3) (= 0 (% n 2)))
                                    (fail where
                                          "if needs condition/value pairs and a final else"))
                                  (let [parts (args-of x env where)
                                        branches (fcollect [i 2 n 2]
                                                   (. parts i))
                                        _ (table.insert branches (. parts n))
                                        t (accumulate [t (. branches 1 :type) _ b (ipairs branches)]
                                            (or (and t (join t b.type))
                                                (fail where
                                                      "if branches have unrelated types")))]
                                    {: op
                                     :args (icollect [i p (ipairs parts)]
                                             (if (and (= 1 (% i 2)) (< i n))
                                                 (expect p BOOL where
                                                         "if condition")
                                                 (coerce p t where "if branch")))
                                     :type t
                                     :at where}))
                                (= op :default)
                                (do
                                  (when (not= n 2)
                                    (fail where
                                          "default takes an option and a value"))
                                  (let [o (elab (. x 2) env where)
                                        d (elab (. x 3) env where)]
                                    (when (not= o.type.kind :option)
                                      (fail where "default expects an option"))
                                    {: op
                                     :args [o
                                            (coerce d o.type.of where :default)]
                                     :type o.type.of
                                     :at where}))
                                (= op :some?)
                                (do
                                  (when (not= n 1)
                                    (fail where "some? takes one operand"))
                                  (let [o (elab (. x 2) env where)]
                                    (when (not= o.type.kind :option)
                                      (fail where "some? expects an option"))
                                    {: op :args [o] :type BOOL :at where}))
                                (= op :let)
                                (do
                                  (when (not= n 2)
                                    (fail where
                                          "let takes bindings and one expression"))
                                  (elab (. x 3) (bind (. x 2) env where) where))
                                (and env.observation (= op :emitted))
                                (let [name (.. "emitted." (tostring (. x 2)))]
                                  (when (not= n 1)
                                    (fail where "emitted takes one output kind"))
                                  (when (not (. env.vars name))
                                    (fail where
                                          (.. "output " (tostring (. x 2))
                                              " is not observable here")))
                                  {:op :var : name :type INT :at where})
                                (. env.helpers op)
                                (let [h (. env.helpers op)
                                      args (args-of x env where)]
                                  (when (not= (length args) (length h.params))
                                    (fail where
                                          (.. op " takes " (length h.params)
                                              " arguments")))
                                  {:op :call
                                   :name op
                                   :args (icollect [i a (ipairs args)]
                                           (coerce a (. h.params i :type) where
                                                   op))
                                   :type h.type
                                   :at where})
                                (fail where
                                      (.. "operation " op
                                          " is not allowed in a machine expression"))))
                          (fail where
                                "tables and sequences are not expressions here"))
               t (fail where (.. "unsupported value of type " t))))))
    ;; ----- Declarations -------------------------------------------------------

    (fn type-form [x where]
      (if (sym? x)
          (case (tostring x)
            :int INT
            :bool BOOL
            :str STR
            name (fail where (.. "unknown type " name)))
          (and (list? x) (sym? (. x 1)))
          (case (tostring (. x 1))
            :enum (let [vs (fcollect [i 2 (length x)] (. x i))]
                    (when (= 0 (length vs)) (fail where "enum needs values"))
                    (each [_ v (ipairs vs)]
                      (when (not= :string (type v))
                        (fail where "enum values must be keywords")))
                    (enum vs))
            :option (do
                      (when (not= 2 (length x))
                        (fail where "option takes one type"))
                      (let [t (type-form (. x 2) where)]
                        (when (= t.kind :option)
                          (fail where "nested options are not supported"))
                        (option t)))
            name (fail where (.. "unknown type constructor " name)))
          (fail where "malformed type")))

    (fn fields-form [tbl where what]
      (when (not (record? tbl))
        (fail where (.. what " must be a table of field types")))
      (icollect [_ [k v] (ipairs (kv-pairs tbl))]
        (do
          (when (= k :type)
            (fail where "the field name type is reserved for the input tag and the output tag"))
          {:name k :type (type-form v (at tbl where))})))

    (fn typed-params [seq where]
      (when (not (sequence? seq))
        (fail where "parameters must be a [name type ...] sequence"))
      (when (not= 0 (% (length seq) 2))
        (fail where "parameters come in name/type pairs"))
      (fcollect [i 1 (length seq) 2]
        {:name (sym-name (. seq i) where :parameter)
         :type (type-form (. seq (+ i 1)) where)}))

    (fn by-name [fields]
      (collect [_ f (ipairs fields)] f.name f.type))

    (fn record-form [tbl env where what ?decl]
      (when (not (record? tbl))
        (fail where (.. what " must be a record literal")))
      (icollect [_ [k v] (ipairs (kv-pairs tbl))]
        (let [t (. (or ?decl env.state-decl) k)]
          (when (not t) (fail where (.. what " sets undeclared field " k)))
          {:field k :value (coerce (elab v env where) t where (.. "field " k))})))

    ;; ----- Outputs ------------------------------------------------------------

    (fn emit-form? [x]
      (and (list? x) (sym? (. x 1)) (= :emit (tostring (. x 1)))))

    (fn before-emits [form]
      "The length of an action form without its trailing emit forms."
      (var n (length form))
      (while (emit-form? (. form n)) (set n (- n 1)))
      n)

    (fn emits [form env outer]
      "The trailing emit forms in order, or nil when no output is declared.
       An omitted option is recorded as an explicit absence."
      (let [out (fcollect [i (+ 1 (before-emits form)) (length form)]
                  (let [e (. form i)
                        where (at e outer)
                        kind (. e 2)
                        decl (. (or env.outputs {}) kind)]
                    (when (not decl)
                      (fail where (.. "emit uses undeclared output " (tostring kind))))
                    (when (> (length e) 3)
                      (fail where "emit takes an output kind and a record"))
                    (let [fields (record-form (or (. e 3) {}) env where
                                              (.. "emit " kind) decl)
                          given (collect [_ f (ipairs fields)] f.field true)]
                      (each [name t (pairs decl)]
                        (when (not (. given name))
                          (when (not= t.kind :option)
                            (fail where (.. "emit " kind " must set field " name)))
                          (table.insert fields {:field name
                                                :value {:op :none :type t :at where}})))
                      (table.sort fields #(< $1.field $2.field))
                      {: kind : fields})))]
        (when env.outputs out)))

    ;; ----- Decision trees -----------------------------------------------------
    ;; on, choose and an enclosing let rewrite to ordinary actions. Conditions
    ;; accumulate from the outside in, so evaluation order follows the text.

    (local OPPOSITE {"=" :not= :not= "=" :< :>= :>= :< :> :<= :<= :>})

    (fn negate [e]
      "The strict negation of a bool node, without stacking a second not."
      (if (= e.op :not) (. e.args 1)
          (. OPPOSITE e.op) {:op (. OPPOSITE e.op) :args e.args :type BOOL :at e.at}
          {:op :not :args [e] :type BOOL :at e.at}))

    (fn conjoin [conditions where]
      "One guard from conditions in order: nested ands flatten, true vanishes."
      (let [args []]
        (each [_ c (ipairs conditions)]
          (if (= c.op :and) (each [_ a (ipairs c.args)] (table.insert args a))
              (not (and (= c.op :lit) (= c.value true))) (table.insert args c)))
        (case (length args)
          0 {:op :lit :value true :type BOOL :at where}
          1 (. args 1)
          _ {:op :and : args :type BOOL :at where})))

    (fn with [conditions c]
      (let [out (icollect [_ x (ipairs conditions)] x)]
        (table.insert out c)
        out))

    (var decide nil)

    (fn decide-all [form first env conditions outer add]
      (when (< (length form) first)
        (fail outer (.. (tostring (. form 1)) " needs an action")))
      (for [i first (length form)]
        (decide (. form i) env conditions outer add)))

    (fn choose [form env conditions where add]
      (let [n (length form)]
        (when (or (< n 3) (= 0 (% n 2)))
          (fail where "choose needs condition/action pairs"))
        (var earlier conditions)
        (for [i 2 n 2]
          (let [test (. form i)
                body (. form (+ i 1))]
            (if (= test :else)
                (do
                  (when (or (= i 2) (< (+ i 1) n))
                    (fail where ":else must be the last of several choose branches"))
                  (decide body env earlier where add))
                (let [c (expect (elab test env where) BOOL (at test where)
                                "choose condition")]
                  (decide body env (with earlier c) where add)
                  (set earlier (with earlier (negate c)))))))))

    (set decide
         (fn [form env conditions outer add]
           (let [where (at form outer)
                 head (and (list? form) (sym? (. form 1)) (tostring (. form 1)))]
             (case head
               :action (let [n (before-emits form)
                             guarded? (= n 4)]
                         (when (not (or guarded? (= n 3)))
                           (fail where
                                 "action inside on takes a name, an optional guard, a record and any emits"))
                         (add {:name (sym-name (. form 2) where "action name")
                               :input env.kind
                               :guard (conjoin (if guarded?
                                                   (with conditions
                                                         (expect (elab (. form 3) env where)
                                                                 BOOL where :guard))
                                                   conditions)
                                               where)
                               :update (record-form (. form n) env where :update)
                               :emit (emits form env where)
                               :at where}))
               :let (decide-all form 3 (bind (. form 2) env where) conditions where add)
               :choose (choose form env conditions where add)
               _ (fail where "on accepts only action, choose and let")))))

    (fn api.elaborate [name stmts]
      "Elaborate a machine named by the symbol `name` from its statement forms."
      (let [where (at name)
            m {:name (sym-name name where "machine name")
               :state nil
               :inputs []
               :params []
               :init nil
               :helpers []
               :actions []
               :invariants []}
            helpers {}
            names {}
            input-kinds {}
            output-kinds {}]
        (fn claim! [n w what]
          (when (. names n) (fail w (.. "duplicate name " n)))
          (tset names n what))

        ;; Declarations first, so statements may appear in any order.
        (each [_ s (ipairs stmts)]
          (let [w (at s where)]
            (when (not (and (list? s) (sym? (. s 1))))
              (fail w "expected a machine statement"))
            (case (tostring (. s 1))
              :state (do
                       (when m.state (fail w "duplicate state declaration"))
                       (set m.state (fields-form (. s 2) w :state)))
              :input (let [kind (. s 2)]
                       (when (not= :string (type kind))
                         (fail w "input kind must be a keyword"))
                       (when (. input-kinds kind)
                         (fail w (.. "duplicate input " kind)))
                       (let [fields (fields-form (or (. s 3) {}) w :input)]
                         (tset input-kinds kind (by-name fields))
                         (table.insert m.inputs {: kind : fields})))
              :output (let [kind (. s 2)]
                        (when (not= :string (type kind))
                          (fail w "output kind must be a keyword"))
                        (when (. output-kinds kind)
                          (fail w (.. "duplicate output " kind)))
                        (let [fields (fields-form (or (. s 3) {}) w :output)]
                          (tset output-kinds kind (by-name fields))
                          ;; Absent, not empty, in a machine without outputs.
                          (set m.outputs (or m.outputs []))
                          (table.insert m.outputs {: kind : fields})))
              _ nil)))
        (when (not m.state) (fail where "missing state declaration"))
        (table.sort m.inputs #(< $1.kind $2.kind))
        (when m.outputs (table.sort m.outputs #(< $1.kind $2.kind)))
        ;; One Input and one Output record per backend: a field name has one type.
        (each [_ [what variants] (ipairs [[:input m.inputs] [:output (or m.outputs [])]])]
          (let [shared {}]
            (each [_ i (ipairs variants)]
              (each [_ f (ipairs i.fields)]
                (case (. shared f.name)
                  t (when (not (same? t f.type))
                      (fail where
                            (.. what " field " f.name
                                " has different types in different " what "s")))
                  _ (tset shared f.name f.type))))))
        (let [state-decl (by-name m.state)]
          (fn action-env [kind who w]
            (let [input (. input-kinds kind)]
              (when (not input)
                (fail w (.. who " uses undeclared input " (tostring kind))))
              {:vars {} : helpers : state-decl :state state-decl : input : kind
               :outputs (when m.outputs output-kinds)}))

          (fn add-action [a]
            (claim! a.name a.at :action)
            (table.insert m.actions a))

          (each [_ s (ipairs stmts)]
            (let [w (at s where)
                  head (tostring (. s 1))]
              (case head
                :defn (let [hname (sym-name (. s 2) w "helper name")
                            params (typed-params (. s 3) w)
                            _ (when (not= 4 (length s))
                                (fail w
                                      "defn takes a name, parameters and one expression"))
                            body (elab (. s 4)
                                       {:vars (by-name params) : helpers} w)]
                        (claim! hname w :helper)
                        (let [h {:name hname
                                 : params
                                 : body
                                 :type body.type
                                 :at w}]
                          (tset helpers hname h)
                          (table.insert m.helpers h)))
                _ nil)))
          (each [_ s (ipairs stmts)]
            (let [w (at s where)
                  head (tostring (. s 1))]
              (case head
                :state nil
                :input nil
                :output nil
                :defn nil
                :init (let [params (typed-params (. s 2) w)
                            env {:vars (by-name params) : helpers : state-decl}
                            requires []]
                        (when m.init (fail w "duplicate init"))
                        (for [i 3 (- (length s) 1)]
                          (let [r (. s i)]
                            (when (not (and (list? r) (sym? (. r 1))
                                            (= :requires (tostring (. r 1)))
                                            (= 2 (length r))))
                              (fail (at r w)
                                    "init expects (requires expr) forms before its record"))
                            (table.insert requires
                                          (expect (elab (. r 2) env w) BOOL w
                                                  :requires))))
                        (let [fields (record-form (. s (length s)) env w :init)
                              given (collect [_ f (ipairs fields)] f.field
                                      true)]
                          (each [_ f (ipairs m.state)]
                            (when (and (not (. given f.name))
                                       (not= f.type.kind :option))
                              (fail w (.. "init must set field " f.name))))
                          (set m.params params)
                          (set m.init {: requires : fields :at w})))
                :action (let [aname (sym-name (. s 2) w "action name")
                              _ (when (not= 5 (before-emits s))
                                  (fail w
                                        "action takes a name, an input kind, a guard, a record and any emits"))
                              env (action-env (. s 3) (.. "action " aname) w)]
                          (add-action {:name aname
                                       :input (. s 3)
                                       :guard (expect (elab (. s 4) env w)
                                                      BOOL w :guard)
                                       :update (record-form (. s 5) env w
                                                            :update)
                                       :emit (emits s env w)
                                       :at w}))
                :on (let [env (action-env (. s 2) :on w)]
                      (when (< (length s) 4)
                        (fail w "on takes an input kind, a condition and actions"))
                      (decide-all s 4 env
                                  [(expect (elab (. s 3) env w) BOOL w
                                           "on condition")]
                                  w add-action))
                :invariant (let [iname (sym-name (. s 2) w "invariant name")
                                 env {:vars {} : helpers :state state-decl}]
                             (when (not= 3 (length s))
                               (fail w
                                     "invariant takes a name and one expression"))
                             (claim! iname w :invariant)
                             (table.insert m.invariants
                                           {:name iname
                                            :expr (expect (elab (. s 3) env w)
                                                          BOOL w :invariant)
                                            :at w}))
                other (fail w (.. "unknown machine statement " other)))))
          (when (not m.init) (fail where "missing init"))
          (when (= 0 (length m.actions))
            (fail where "a machine needs an action"))
          m)))

    ;; Companion properties use exactly the invariant expression scope.
    (fn api.predicate [machine form where]
      (let [helpers (collect [_ h (ipairs machine.helpers)] h.name h)
            env {:vars {} : helpers :state (by-name machine.state)}]
        (expect (elab form env where) BOOL where :predicate)))

    ;; Extra bindings exist only for companion transition predicates.
    (fn api.transition-predicate [machine kind form where conclusion]
      (let [fields (accumulate [found nil _ v (ipairs machine.inputs)]
                     (if (= v.kind kind) v.fields found))
            helpers (collect [_ h (ipairs machine.helpers)] h.name h)
            vars {}]
        (when (not fields) (fail where (.. "unknown input " (tostring kind))))
        (each [_ f (ipairs machine.state)]
          (tset vars (.. "pre." f.name) f.type)
          (when conclusion (tset vars (.. "post." f.name) f.type)))
        (when conclusion
          (set vars.action STR)
          ;; How many outputs of each kind the step emitted.
          (each [_ o (ipairs (or machine.outputs []))]
            (tset vars (.. "emitted." o.kind) INT)))
        (expect (elab form {: vars : helpers : kind :input (by-name fields)
                            :observation true} where) BOOL where :predicate)))

    (fn api.elaborate-form [form]
      "Elaborate a whole (defmachine name ...) form."
      (when (not (and (list? form) (sym? (. form 1))
                      (= :defmachine (tostring (. form 1)))))
        (fail (at form) "expected (defmachine name ...)"))
      (api.elaborate (. form 2) (fcollect [i 3 (length form)] (. form i))))

    api))

;; ----- Normal form ----------------------------------------------------------

(fn M.strip-locations [x]
  "A copy of an IR value without source locations, for comparing two
   elaborations of the same machine from different files."
  (if (= :table (type x))
      (collect [k v (pairs x)]
        (when (not= k :at) (values k (M.strip-locations v))))
      x))

(fn M.erase-outputs [m]
  "The same machine without outputs, which leaves its transitions unchanged."
  (let [out (collect [k v (pairs m)] k v)]
    (set out.outputs nil)
    (set out.actions (icollect [_ a (ipairs m.actions)]
                       (collect [k v (pairs a)] (when (not= k :emit) (values k v)))))
    out))

(fn M.string-literals [m field]
  "String values the machine may store in state field `field`: literals its
   init and updates assign, for finite check domains."
  (let [out []]
    (fn walk [e]
      (when (= :table (type e))
        (when (and (= e.op :lit) (= :string (type e.value)))
          (table.insert out e.value))
        (each [_ a (ipairs (or e.args []))]
          (walk a))
        (when e.arg (walk e.arg))))

    (each [_ f (ipairs (or (and m.init m.init.fields) []))]
      (when (= f.field field) (walk f.value)))
    (each [_ a (ipairs m.actions)]
      (each [_ f (ipairs a.update)]
        (when (= f.field field) (walk f.value))))
    (sorted-unique out)))

M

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

;; What a machine's source declared before arrays and constants disappeared,
;; for companion properties written against that source. Not part of the IR.
(local surface (setmetatable {} {:__mode :k}))

;; The declared name of a flat field without its array indices: jobs1-id comes
;; from jobs-id. Domains use it to give all elements one bound.
(local origin (setmetatable {} {:__mode :k}))

;; A machine and the one its checking block describes, each found from the
;; other. Kept beside the IR, so no emitter, export or wire format carries it.
(local checks (setmetatable {} {:__mode :k}))
(local ships (setmetatable {} {:__mode :k}))

;; The widest generated lookup. Lua limits a call's registers, so a longer
;; array is read in blocks of this many elements.
(local BLOCK 50)

;; ----- Types ----------------------------------------------------------------

(local INT {:kind :int})
(local BOOL {:kind :bool})
(local STR {:kind :str})
(local NONE {:kind :none})
(local EMPTY {:kind :empty})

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
    :array (.. "(array " (if t.keys (M.type-string {:kind :enum :values t.keys}) t.size)
               " " (M.type-string t.of) ")")
    :record (.. "{" (table.concat (icollect [_ f (ipairs t.fields)]
                                    (.. ":" f.name " " (M.type-string f.type))) " ") "}")
    :queue (.. "(queue " (M.type-string t.of) ")")
    :empty "an empty queue"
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
  (if (same? a b) a
      (and (= a.kind :empty) (= b.kind :queue)) b
      (and (= a.kind :queue) (= b.kind :empty)) a
      (and (= a.kind :array) (= b.kind :array))
      (when (= a.size b.size)
        (case (join a.of b.of) t {:kind :array :size a.size :of t :keys (or a.keys b.keys)}))
      (and (= a.kind :record) (= b.kind :record))
      (when (= (length a.fields) (length b.fields))
        (let [out []]
          (each [i f (ipairs a.fields)]
            (let [g (. b.fields i)
                  t (and (= f.name g.name) (join f.type g.type))]
              (when t (table.insert out {:name f.name :type t}))))
          (when (= (length out) (length a.fields)) {:kind :record :fields out})))
      (and (= a.kind :none) (= b.kind :none)) NONE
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
    [:queue :empty] true
    [:str k] (stringy? t)
    [:enum :strlit] (member? target.values t.value)
    [:enum :enum] (accumulate [ok true _ v (ipairs t.values)]
                    (and ok (member? target.values v)))
    _ (same? target t)))

;; ----- Diagnostics ----------------------------------------------------------

(fn at [node ?outer]
  "file:line of node, else of the enclosing form (a node or a location)."
  ;; A record literal may have a field called line, so ask for a reader's marks.
  (if (and (= :table (type node)) (= :number (type node.line))
           (or node.filename node.bytestart))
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
    ;; Names of the fields that only a checking block declares.
    (var check-only {})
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

    ;; ----- Fixed ranges and arrays --------------------------------------------
    ;; Constants and for indices are known while elaborating. An array is a
    ;; vector node that exists only here: its elements become scalar fields,
    ;; so no later stage sees an array, an index or a loop.

    (fn extend [env changes]
      (let [out (collect [k v (pairs env)] k v)]
        (each [k v (pairs changes)] (tset out k v))
        out))

    (fn rebind [scope name value]
      (let [out (collect [k v (pairs (or scope {}))] k v)]
        (tset out name value)
        out))

    (fn static [x env]
      "The value of a form built from constants, indices and literals, and
       whether it mentions a constant or index. nil when it is not static."
      (fn both-int [a b] (and (= :integer (math.type a)) (= :integer (math.type b))))
      (case (type x)
        :number (values (when (= :integer (math.type x)) x) false)
        :boolean (values x false)
        :table
        (if (sym? x)
            (let [name (tostring x)]
              (if (and env.lets (not= nil (. env.lets name))) nil
                  (let [v (. (or env.consts {}) name)]
                    (values v (not= nil v)))))
            (and (list? x) (sym? (. x 1)) (= nil (. env.helpers (tostring (. x 1)))))
            (let [op (tostring (. x 1))
                  n (length x)]
              (if (or (= op :and) (= op :or))
                  (do
                    (var out (= op :and))
                    (var used false)
                    (for [i 2 n &until (or (= out nil) (not= out (= op :and)))]
                      (let [(v touched) (static (. x i) env)]
                        (set used (or used touched))
                        (set out (when (= :boolean (type v)) v))))
                    (values (when (> n 2) out) used))
                  (= op :if)
                  (do
                    (var out nil)
                    (var used false)
                    (var done (or (< n 4) (not= 0 (% n 2))))
                    (for [i 2 n 2 &until done]
                      (let [(c touched) (static (. x i) env)]
                        (set used (or used touched))
                        (if (= i n) (do (set out c) (set done true))
                            (= c true) (let [(v more) (static (. x (+ i 1)) env)]
                                         (set used (or used more))
                                         (set out v)
                                         (set done true))
                            (not= c false) (set done true))))
                    (values out used))
                  (= op :not)
                  (let [(v touched) (static (. x 2) env)]
                    (values (when (and (= n 2) (= :boolean (type v))) (not v)) touched))
                  (= n 3)
                  (let [(a ta) (static (. x 2) env)
                        (b tb) (static (. x 3) env)
                        v (if (or (= a nil) (= b nil)) nil
                              (and (or (= op "=") (= op :not=)) (= (type a) (type b)))
                              (= (= a b) (= op "="))
                              (not (both-int a b)) nil
                              (case op
                                :< (< a b)
                                :<= (<= a b)
                                :> (> a b)
                                :>= (>= a b)
                                ;; Leave overflow to run time, where it is defined.
                                "+" (let [r (+ a b)] (when (= (< r a) (< b 0)) r))
                                "-" (let [r (- a b)] (when (= (> r a) (< b 0)) r))
                                "*" (let [r (* a b)]
                                      (when (or (= a 0) (= b 0)
                                                (and (= 0 (math.fmod r a)) (= b (// r a))
                                                     (not (and (= a -1) (= b math.mininteger)))
                                                     (not (and (= b -1) (= a math.mininteger)))))
                                        r))
                                :min (math.min a b)
                                :max (math.max a b)))]
                    (values v (or ta tb))))))))

    (fn constant [x env kind where what]
      (let [v (pick-values 1 (static x env))]
        (when (not (if (= kind :int) (= :integer (math.type v)) (= kind (type v))))
          (fail where (.. what " must be a constant " kind)))
        v))

    (fn ranges [seq env where visit]
      "Call visit with env extended for each choice of [i lo hi ... :when test]."
      (when (or (not (sequence? seq)) (< (length seq) 3))
        (fail where "for needs [index low high ...]"))
      (fn go [p env]
        (let [x (. seq p)]
          (if (= x nil) (visit env)
              (= x :when)
              (do
                (when (not= (length seq) (+ p 1))
                  (fail where ":when takes one condition and comes last"))
                (when (constant (. seq (+ p 1)) env :boolean where ":when") (visit env)))
              (let [name (sym-name x where "for index")]
                (when (or (= name :nil) (string.find name "[.&]"))
                  (fail where (.. "for cannot bind " name)))
                (when (= nil (. seq (+ p 2)))
                  (fail where "for needs [index low high ...]"))
                (for [i (constant (. seq (+ p 1)) env :int where "for bound")
                        (constant (. seq (+ p 2)) env :int where "for bound")]
                  (go (+ p 3) (extend env {:consts (rebind env.consts name i)
                                           :lets (rebind env.lets name nil)})))))))
      (go 1 env))

    (fn label [x env where what]
      "A name or tag: written out, or [part ...] joined with hyphens where a
       string part is literal and any other part is a constant integer."
      (if (sequence? x)
          (table.concat (fcollect [i 1 (length x)]
                          (let [part (. x i)]
                            (if (= :string (type part)) part
                                (tostring (constant part env :int where
                                                    (.. what " part"))))))
                        "-")
          x))

    (fn vector [items of where ?keys]
      {:op :vector : items :type {:kind :array :size (length items) : of :keys ?keys} :at where})

    ;; A record is a node that exists only here, like an array.
    (fn fields-node [items type where] {:op :fields : items : type :at where})

    (fn composite? [node] (or (= node.op :vector) (= node.op :fields)))

    (var coerce nil)

    (fn fit [node target where what]
      "Coerce node, filling every element of an array from one scalar."
      (if (= target.kind :record)
          (let [items {}]
            (when (not= node.op :fields)
              (fail where (.. what " expects " (M.type-string target) ", got "
                              (M.type-string node.type))))
            (each [_ f (ipairs target.fields)]
              (tset items f.name
                    (case (. node.items f.name)
                      v (fit v f.type where (.. what " " f.name))
                      _ (if (= f.type.kind :option) {:op :none :type f.type :at where}
                            (fail where (.. what " must set " f.name))))))
            (each [_ f (ipairs node.type.fields)]
              (when (not (. items f.name))
                (fail where (.. what " has no field " f.name))))
            (fields-node items target where))
          (not= target.kind :array) (coerce node target where what)
          (and target.keys (= node.op :fields)
               (accumulate [named true k (pairs node.items)] (and named (member? target.keys k))))
          (vector (icollect [_ k (ipairs target.keys)]
                    (fit (or (. node.items k) (fail where (.. what " must set " k)))
                         target.of where what))
                  target.of where target.keys)
          (= node.op :vector)
          (do
            (when (not= target.size (length node.items))
              (fail where (.. what " expects " (M.type-string target) ", got "
                              (M.type-string node.type))))
            (vector (icollect [_ x (ipairs node.items)] (fit x target.of where what))
                    target.of where target.keys))
          (vector (fcollect [_ 1 target.size] (fit node target.of where what))
                  target.of where target.keys)))

    (fn element [t i nested]
      "The part of a flat name that selects element i of an array."
      (if t.keys (.. "-" (. t.keys i)) nested (.. "-" i) (tostring i)))

    (fn flatten [name t visit]
      "Visit the scalar fields of a declared field: succ becomes succ1-1, ...
       and head becomes head-seq, ... with the path and name without indices."
      (fn go [prefix t path loose]
        (fn step [k] (let [p (icollect [_ x (ipairs path)] x)] (table.insert p k) p))
        (case t.kind
          :array (for [i 1 t.size]
                   (go (.. prefix (element t i (< 0 (length path)))) t.of (step i) loose))
          :record (each [_ f (ipairs t.fields)]
                    (go (.. prefix "-" f.name) f.type (step f.name) (.. loose "-" f.name)))
          _ (visit prefix t path loose)))
      (go name t [] name))

    (fn field-node [op name t where ?nested]
      "A reference to a declared field, element by element for an array or record."
      (case t.kind
        :array (vector (fcollect [i 1 t.size]
                         (field-node op (.. name (element t i ?nested)) t.of where true))
                       t.of where t.keys)
        :record (fields-node (collect [_ f (ipairs t.fields)]
                               f.name (field-node op (.. name "-" f.name) f.type where true))
                             t where)
        _ (if (= op :var) {:op :var : name :type t :at where}
              {: op :field name :type t :at where})))

    (fn scalars [node visit]
      "Visit the scalar nodes of a value in the order flatten names them."
      (case node.op
        :vector (each [_ x (ipairs node.items)] (scalars x visit))
        :fields (each [_ f (ipairs node.type.fields)] (scalars (. node.items f.name) visit))
        _ (visit node)))

    (fn flat-fields [fields where what]
      "Declared fields as scalar ones, sorted by name when they are a record."
      (let [out [] seen {}]
        (each [_ f (ipairs fields)]
          (flatten f.name f.type
            (fn [name t _ loose]
              (when (. seen name)
                (fail where (.. what " " name " is declared twice after expanding arrays")))
              (tset seen name true)
              (let [flat {: name :type t}]
                (tset origin flat loose)
                (table.insert out flat)))))
        out))

    (set coerce (fn [node target where what]
      "Check node fits target and make option construction explicit."
      (when (not (assignable? target node.type))
        (fail where (.. what " expects " (M.type-string target) ", got "
                        (M.type-string node.type))))
      (if (and (= target.kind :option) (= node.type.kind :none))
          {:op :none :type target :at node.at}
          (and (= target.kind :option) (not= node.type.kind :option))
          {:op :some :arg node :type target :at node.at}
          (= node.type.kind :empty) {:op :queue :args [] :type target :at node.at}
          node)))

    (var elab nil)
    (var read-index nil)
    (var write-index nil)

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
        (when (or (= t.kind :queue) (= t.kind :empty))
          (fail where "queues cannot be compared, but their lengths and items can"))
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
            parts (icollect [p (string.gmatch name "[^.]+")] p)
            [root field] parts
            prefix (.. root "." (or field ""))
            dotted (< 1 (length parts))]
        (fn follow [node first]
          "The part of a record that the rest of a dotted name selects."
          (accumulate [node node i p (ipairs parts)]
            (if (< i first) node
                (or (and (= node.op :fields) (. node.items p))
                    (fail where (.. (table.concat parts "." 1 (- i 1)) " has no field " p))))))
        (if (= name :nil) {:op :none :type NONE :at where}
            (and env.lets (. env.lets name)) (. env.lets name)
            (and env.consts (not= nil (. env.consts name)))
            (let [value (. env.consts name)]
              {:op :lit : value :type (if (= :boolean (type value)) BOOL INT) :at where})
            (and env.observation (. env.vars name))
            (field-node :var name (. env.vars name) where)
            (and dotted (= :fields (?. env.lets root :op))) (follow (. env.lets root) 2)
            (and dotted env.observation (. env.vars prefix))
            (follow (field-node :var prefix (. env.vars prefix) where) 3)
            (and dotted (. env.vars root))
            (follow (field-node :var root (. env.vars root) where) 2)
            (and dotted (= root :state))
            (let [t (and env.state (. env.state field))]
              (when (not env.state)
                (fail where "state is not available here"))
              (when (not t)
                (fail where (if (. check-only field)
                                (.. "state field " field " exists only while checking")
                                (.. "undeclared state field " field))))
              (follow (field-node :state field t where) 3))
            (and dotted (= root :input))
            (let [t (and env.input (. env.input field))]
              (when (not env.input)
                (fail where "input is not available here"))
              (when (not t)
                (fail where
                      (.. "input " env.kind " has no field " field)))
              (follow (field-node :input field t where) 3))
            (case (. env.vars name)
              t (field-node :var name t where)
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
            ;; A static value stays static, so it can still index an array.
            (let [(v touched) (static (. seq (+ i 1)) inner)
                  known (and touched (not= v nil))]
              (tset lets name (when (not known) (elab (. seq (+ i 1)) inner where)))
              (set inner.consts (rebind inner.consts name (when known v))))))
        inner))

    (fn loop [form env where]
      "The elements of an expression (for [...] value)."
      (when (not= 3 (length form))
        (fail where "for takes ranges and one expression"))
      (let [items []]
        (ranges (. form 2) env where
                #(table.insert items (elab (. form 3) $1 where)))
        items))

    (fn loop? [x]
      (and (list? x) (sym? (. x 1)) (= :for (tostring (. x 1)))))

    (fn connective [op form env where]
      "and/or whose operands may be static or a for. Static operands vanish or
       decide the result, and a for contributes one operand per element."
      (let [neutral (= op :and)
            args []]
        (var decided false)
        (var special false)
        (for [i 2 (length form) &until decided]
          (let [x (. form i)
                (v touched) (static x env)]
            (if (and touched (not= v nil))
                (do
                  (set special true)
                  (when (not= :boolean (type v))
                    (fail where (.. op " expects bool, got int")))
                  (when (not= v neutral) (set decided true)))
                (loop? x)
                (do
                  (set special true)
                  (each [_ item (ipairs (loop x env where))]
                    (let [e (expect item BOOL where op)]
                      (if (and (= e.op :lit) (= e.value neutral)) nil
                          (= e.op :lit) (set decided true)
                          (table.insert args e)))))
                (table.insert args (expect (elab x env where) BOOL where op)))))
        (if (and special decided) {:op :lit :value (not neutral) :type BOOL :at where}
            (and special (= 0 (length args))) {:op :lit :value neutral :type BOOL :at where}
            (and special (= 1 (length args))) (. args 1)
            {: op : args :type BOOL :at where})))

    (fn branch [conditions nodes t where what]
      "One if per scalar of type t, so a choice between records or arrays is a
       choice between their parts. The conditions are shared, not repeated."
      (if (= 0 (length conditions)) (fit (. nodes 1) t where what)
          (= t.kind :array)
          (let [nodes (icollect [_ n (ipairs nodes)] (fit n t where what))]
            (vector (fcollect [i 1 t.size]
                      (branch conditions (icollect [_ n (ipairs nodes)] (. n.items i)) t.of where what))
                    t.of where t.keys))
          (= t.kind :record)
          (let [nodes (icollect [_ n (ipairs nodes)] (fit n t where what))]
            (fields-node (collect [_ f (ipairs t.fields)]
                           f.name (branch conditions (icollect [_ n (ipairs nodes)] (. n.items f.name))
                                          f.type where what))
                         t where))
          (let [args []]
            (each [i c (ipairs conditions)]
              (table.insert args c)
              (table.insert args (coerce (. nodes i) t where what)))
            (table.insert args (coerce (. nodes (length nodes)) t where what))
            {:op :if : args :type t :at where})))

    (fn array-arg [form env where op]
      (let [a (elab (. form 2) env where)]
        (when (not= a.op :vector)
          (fail where (.. op " expects an array, got " (M.type-string a.type))))
        a))

    (fn var-of [name t where] {:op :var : name :type t :at where})
    (fn int-of [value where] {:op :lit : value :type INT :at where})

    (fn substitute [e given]
      (case e.op
        :var (. given e.name)
        (where _ e.args) (let [out (collect [k v (pairs e)] k v)]
                           (set out.args (icollect [_ a (ipairs e.args)] (substitute a given)))
                           out)
        _ e))

    (fn generated [env where key base params type args body]
      "A call of the generated helper `key`, built once per machine. Outside a
       machine there is nowhere to declare it, so its body is used directly."
      (if env.lift
          {:op :call :name (env.lift key base #{:name $1 : params :body (body) : type :at where})
           : args : type :at where}
          (substitute (body) (collect [i p (ipairs params)] p.name (. args i)))))

    (fn lookup [items t index fallback env where]
      "Element `index` of scalar nodes, or the fallback outside their range."
      (let [size (length items)]
        (if (> size BLOCK)
            ;; Subtraction cannot overflow after the comparison before it.
            (let [parts []]
              (for [first 1 size BLOCK]
                (let [last (math.min size (+ first BLOCK -1))
                      block (fcollect [i first last] (. items i))
                      shifted (if (= first 1) index
                                  {:op "-" :args [index (int-of (- first 1) where)]
                                   :type INT :at where})]
                  (when (< last size)
                    (table.insert parts {:op :<= :args [index (int-of last where)]
                                         :type BOOL :at where}))
                  (table.insert parts (lookup block t shifted fallback env where))))
              {:op :if :args parts :type t :at where})
            (let [params [{:name :index :type INT} {:name :fallback :type t}]
                  args [index fallback]]
              (each [i x (ipairs items)]
                (table.insert params {:name (.. :v i) :type t})
                (table.insert args (coerce x t where :at)))
              (generated env where (.. "at-" size "-" (M.type-string t)) (.. "at-" size)
                         params t args
                (fn []
                  (let [parts []]
                    (for [i 1 size]
                      (table.insert parts {:op "=" :args [(var-of :index INT where) (int-of i where)]
                                           :type BOOL :at where})
                      (table.insert parts (var-of (.. :v i) t where)))
                    (table.insert parts (var-of :fallback t where))
                    {:op :if :args parts :type t :at where})))))))

    ;; Multiplication, extremes and counting are helpers over + - < and if.

    (fn binary [op a b type where] {: op :args [a b] : type :at where})

    (fn times [k node env where]
      "k * node by doubling. Every partial sum lies between zero and the
       product, so one overflows exactly when the product does."
      (let [x (var-of :x INT where)
            params [{:name :x :type INT}]
            make #(generated env where (.. "times" $1) (.. "times-" $1) params INT [$2] $3)]
        (if (< k 0) (times (- k) (make :minus node #(binary "-" (int-of 0 where) x INT where)) env where)
            (= k 0) (make 0 node #(binary "-" x x INT where))
            (= k 1) node
            (= k 2) (make 2 node #(binary "+" x x INT where))
            (make k node
              (fn []
                (let [half (times (// k 2) x env where)
                      double (times 2 half env where)]
                  (if (= 0 (% k 2)) double (binary "+" double x INT where))))))))

    (fn product [form env where]
      (when (not= 3 (length form)) (fail where "* takes two operands"))
      (let [a (pick-values 1 (static (. form 2) env))
            b (pick-values 1 (static (. form 3) env))
            k (if (= :integer (math.type a)) a b)
            other (. form (if (= :integer (math.type a)) 3 2))]
        (when (not= :integer (math.type k))
          (fail where "* needs a constant int operand"))
        (when (= k math.mininteger) (fail where "constant operand of * is too large"))
        (times k (expect (elab other env where) INT where "*") env where)))

    (fn extreme [op form env where]
      (when (< (length form) 3) (fail where (.. op " needs at least two operands")))
      (let [args (icollect [_ a (ipairs (args-of form env where))] (expect a INT where op))
            [a b] [(var-of :a INT where) (var-of :b INT where)]]
        (accumulate [out (. args 1) i x (ipairs args)]
          (if (= i 1) out
              (generated env where op (.. op "-of-2") [{:name :a :type INT} {:name :b :type INT}]
                         INT [out x]
                         #{:op :if :type INT :at where
                           :args [(binary (if (= op :min) :< :>) a b BOOL where) a b]})))))

    (fn tally [form env where]
      "How many elements of a bool array are true."
      (when (not= 2 (length form)) (fail where "count takes one bool array"))
      (let [ones []]
        (scalars (array-arg form env where :count)
          #(table.insert ones
             (generated env where :one "one-if" [{:name :b :type BOOL}] INT
                        [(expect $1 BOOL where "count element")]
                        #{:op :if :type INT :at where
                          :args [(var-of :b BOOL where) (int-of 1 where) (int-of 0 where)]})))
        ;; A balanced sum, since Lua limits how deeply expressions nest.
        (fn sum [i j]
          (if (= i j) (. ones i)
              (let [mid (// (+ i j) 2)]
                (binary "+" (sum i mid) (sum (+ mid 1) j) INT where))))
        (sum 1 (length ones))))

    (fn first-index [form env where]
      "The first index of one range whose condition holds, else a fallback."
      (when (not= 4 (length form))
        (fail where "first takes a range, a condition and a fallback"))
      (let [seq (. form 2)
            parts []]
        (when (not (and (sequence? seq) (or (= 3 (length seq)) (= :when (. seq 4)))))
          (fail where "first takes one [index low high] range"))
        (ranges seq env where
          (fn [inner]
            (table.insert parts (expect (elab (. form 3) inner where) BOOL where "first condition"))
            (table.insert parts (int-of (. inner.consts (tostring (. seq 1))) where))))
        (table.insert parts (expect (elab (. form 4) env where) INT where "first fallback"))
        (if (= 1 (length parts)) (. parts 1)
            {:op :if :args parts :type INT :at where})))

    ;; ----- Arrays indexed by name ---------------------------------------------

    (fn key-tests [keys index-form env where op]
      "The position of a literal name, or nil, the index and the names it may
       have as [position test] pairs, and whether they cover its type."
      (let [index (elab index-form env where)
            possible (str-values index.type)]
        (when (not (stringy? index.type))
          (fail where (.. op " index expects " (M.type-string {:kind :enum :values keys})
                          ", got " (M.type-string index.type))))
        (if (= index.op :lit)
            (or (accumulate [at nil i k (ipairs keys)] (if (= k index.value) i at))
                (fail where (string.format "%q is not one of %s" index.value
                                           (M.type-string {:kind :enum :values keys}))))
            (values nil
                    (icollect [i k (ipairs keys)]
                      (when (or (not possible) (member? possible k))
                        [i (comparison "=" index {:op :lit :value k :type (strlit k) :at where} where)]))
                    (accumulate [all (not= nil possible) _ v (ipairs (or possible []))]
                      (and all (member? keys v)))))))

    (fn read-key [a form env where]
      (let [{: items :type {: keys :of t}} a
            (known tests total) (key-tests keys (. form 3) env where :at)
            fallback (when (= 4 (length form)) (fit (elab (. form 4) env where) t where "at fallback"))]
        (if known (. items known)
            (let [conditions [] nodes []]
              (each [i [k test] (ipairs tests)]
                (when (or fallback (not total) (< i (length tests))) (table.insert conditions test))
                (table.insert nodes (. items k)))
              (if fallback (table.insert nodes fallback)
                  (not total) (fail where "an index that may be another name needs a fallback"))
              (branch conditions nodes t where :at)))))

    (fn write-key [a form env where]
      (let [{: items :type {: keys :of t}} a
            value (fit (elab (. form 4) env where) t where "put value")
            (known tests) (key-tests keys (. form 3) env where :put)
            by-position (collect [_ [i test] (ipairs (or tests []))] i test)]
        (vector (icollect [i x (ipairs items)]
                  (if (= i known) value
                      (. by-position i) (branch [(. by-position i)] [value x] t where :put)
                      x))
                t where keys)))

    ;; ----- Queues ---------------------------------------------------------------
    ;; A queue stays one value in the IR, since its length is not known here.
    ;; Its items are scalars or records of scalars, and every operation is total.

    (fn queue-arg [form env where op]
      (let [q (elab (. form 2) env where)]
        (when (not= q.type.kind :queue)
          (fail where (.. op " expects a queue, got " (M.type-string q.type))))
        q))

    (fn item-at [q form env where]
      (let [i (expect (elab (. form 3) env where) INT where "at index")
            of q.type.of
            fallback (when (= 4 (length form)) (fit (elab (. form 4) env where) of where "at fallback"))]
        (fn read [field t ?fallback]
          (let [raw {:op :item :args [q i] : field :type (if (= t.kind :option) t (option t)) :at where}]
            (if (not ?fallback) raw
                (= t.kind :option)
                {:op :if :type t :at where
                 :args [{:op :and :type BOOL :at where
                         :args [(binary :>= i (int-of 1 where) BOOL where)
                                (binary :<= i {:op :length :args [q] :type INT :at where} BOOL where)]}
                        raw ?fallback]}
                {:op :default :args [raw ?fallback] :type t :at where})))
        (if (= of.kind :record)
            (let [items (collect [_ f (ipairs of.fields)]
                          f.name (read f.name f.type (?. fallback :items f.name)))]
              (fields-node items {:kind :record
                                  :fields (icollect [_ f (ipairs of.fields)]
                                            {:name f.name :type (. items f.name :type)})} where))
            (read nil of fallback))))

    (fn push [form env where]
      (when (not= 3 (length form)) (fail where "push takes a queue and an item"))
      (fn stored [t]
        "The type of a new queue's item: a literal string is just a string."
        (case t.kind
          :strlit STR
          :record {:kind :record :fields (icollect [_ f (ipairs t.fields)]
                                           {:name f.name :type (stored f.type)})}
          (where (or :int :bool :str :enum :option)) t
          _ (fail where (.. "a new queue cannot hold " (M.type-string t)))))
      (let [q (elab (. form 2) env where)
            item (elab (. form 3) env where)
            q (if (= q.type.kind :empty)
                  (coerce q {:kind :queue :of (stored item.type)} where "push")
                  (queue-arg form env where :push))
            args [q]]
        (scalars (fit item q.type.of where "push item") #(table.insert args $1))
        {:op :push : args :type q.type :at where}))

    (fn remove [form env where]
      (when (not= 3 (length form)) (fail where "remove takes a queue and an index"))
      (let [q (queue-arg form env where :remove)]
        {:op :remove :args [q (expect (elab (. form 3) env where) INT where "remove index")]
         :type q.type :at where}))

    (fn capture [body binder]
      "body with every name from outside turned into a parameter, so the
       condition of a find is closed and nothing outside it is shared with it."
      (let [params [] args [] known {} copies {}]
        (fn own? [name]
          (or (= name binder) (= (.. binder ".") (string.sub name 1 (+ 1 (length binder))))))
        (fn walk [e]
          (or (. copies e)
              (let [out (if (or (= e.op :state) (= e.op :input)
                                (and (= e.op :var) (not (own? e.name))))
                            (let [key (.. e.op "." (or e.field e.name))]
                              (when (not (. known key))
                                (tset known key (.. "capture" (+ 1 (length params))))
                                (table.insert params {:name (. known key) :type e.type})
                                (table.insert args e))
                              {:op :var :name (. known key) :type e.type :at e.at})
                            (let [copy (collect [k v (pairs e)] k v)]
                              (when e.args (set copy.args (icollect [_ a (ipairs e.args)] (walk a))))
                              (when e.arg (set copy.arg (walk e.arg)))
                              copy))]
                (tset copies e out)
                out)))
        (values (walk body) params args)))

    (fn find [form env where]
      "The index of the first item whose condition holds, or zero."
      (let [seq (. form 2)]
        (when (not (and (= 3 (length form)) (sequence? seq) (= 2 (length seq))))
          (fail where "find takes [name queue] and a condition"))
        (let [name (sym-name (. seq 1) where "find name")
              q (queue-arg [nil (. seq 2)] env where :find)
              depth (+ 1 (or env.depth 0))
              binder (.. :item depth)
              of q.type.of
              item (if (= of.kind :record)
                       (fields-node (collect [_ f (ipairs of.fields)]
                                      f.name {:op :var :name (.. binder "." f.name) :type f.type :at where})
                                    of where)
                       {:op :var :name binder :type of :at where})]
          (when (or (= name :nil) (string.find name "[.&]"))
            (fail where (.. "find cannot bind " name)))
          (let [(body params captured)
                (capture (expect (elab (. form 3)
                                       (extend env {: depth :lets (rebind env.lets name item)
                                                    :consts (rebind env.consts name nil)}) where)
                                 BOOL where "find condition") binder)
                args [q]]
            (each [_ a (ipairs captured)] (table.insert args a))
            {:op :find : args : params :item binder : body :type INT :at where}))))

    (fn read-at [form env where]
      (when (or (< (length form) 3) (> (length form) 4))
        (fail where "at takes an array, an index and an optional fallback"))
      (let [a (elab (. form 2) env where)]
        (if (= a.type.kind :queue) (item-at a form env where)
            a.type.keys (read-key a form env where)
            (read-index form env where))))

    (set read-index (fn [form env where]
      (let [{: items :type {: size :of t}} (array-arg form env where :at)
            i (pick-values 1 (static (. form 3) env))
            fallback (when (= 4 (length form))
                       (fit (elab (. form 4) env where) t where "at fallback"))]
        (if (= :integer (math.type i))
            (or (?. items i) fallback
                (fail where (.. "index " i " is outside 1 to " size)))
            (let [index (expect (elab (. form 3) env where) INT where "at index")]
              (when (not fallback) (fail where "a computed index needs a fallback"))
              (fn pick [items fallback t]
                (case t.kind
                  :array (vector (fcollect [k 1 t.size]
                                   (pick (icollect [_ x (ipairs items)] (. x.items k))
                                         (. fallback.items k) t.of)) t.of where t.keys)
                  :record (fields-node (collect [_ f (ipairs t.fields)]
                                         f.name (pick (icollect [_ x (ipairs items)] (. x.items f.name))
                                                      (. fallback.items f.name) f.type)) t where)
                  _ (lookup items t index fallback env where)))
              (pick items fallback t))))))

    (fn write-at [form env where]
      (when (not= 4 (length form)) (fail where "put takes an array, an index and a value"))
      (let [a (array-arg form env where :put)]
        (if a.type.keys (write-key a form env where) (write-index form env where))))

    (set write-index (fn [form env where]
      (let [{: items :type {: size :of t}} (array-arg form env where :put)
            value (fit (elab (. form 4) env where) t where "put value")
            i (pick-values 1 (static (. form 3) env))]
        (if (= :integer (math.type i))
            (do
              (when (or (< i 1) (> i size))
                (fail where (.. "index " i " is outside 1 to " size)))
              (vector (icollect [k x (ipairs items)] (if (= k i) value x)) t where))
            (let [index (expect (elab (. form 3) env where) INT where "put index")]
              (fn choose [k new old t]
                (branch [{:op "=" :args [index {:op :lit :value k :type INT :at where}]
                          :type BOOL :at where}]
                        [new old] t where :put))
              (vector (icollect [k x (ipairs items)] (choose k value x t)) t where))))))

    (fn same-elements [a b where]
      (let [args []]
        (fn go [a b]
          (if (and (= a.op :vector) (= b.op :vector) (= (length a.items) (length b.items)))
              (each [k x (ipairs a.items)] (go x (. b.items k)))
              (and (= a.op :fields) (= b.op :fields) (join a.type b.type))
              (each [_ f (ipairs a.type.fields)] (go (. a.items f.name) (. b.items f.name)))
              (table.insert args (comparison "=" a b where))))
        (go a b)
        (if (= 1 (length args)) (. args 1) {:op :and : args :type BOOL :at where})))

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
                            (if (let [(v touched) (static x env)]
                                  (and touched (not= v nil)))
                                (let [value (pick-values 1 (static x env))]
                                  {:op :lit : value :at where
                                   :type (if (= :boolean (type value)) BOOL INT)})
                                (or (= op :and) (= op :or))
                                (do
                                  (when (and (< n 2) (not (and (= n 1) (loop? (. x 2)))))
                                    (fail where
                                          (.. op " needs at least two operands")))
                                  (connective op x env where))
                                (= op :for)
                                (let [items (loop x env where)
                                      t (accumulate [t (?. items 1 :type) _ e (ipairs items)]
                                          (or (and t (join t e.type))
                                              (fail where "for elements have unrelated types")))]
                                  (when (not t) (fail where "for has no elements"))
                                  (vector items t where))
                                (= op :at) (read-at x env where)
                                (= op :put) (write-at x env where)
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
                                  (let [a (elab (. x 2) env where)
                                        b (elab (. x 3) env where)]
                                    (if (and (composite? a) (composite? b))
                                        (let [e (same-elements a b where)]
                                          (if (= op "=") e
                                              {:op :not :args [e] :type BOOL :at where}))
                                        (comparison op a b where))))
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
                                  ;; A static condition selects its branch here, so
                                  ;; the others may be meaningless for this index.
                                  (let [parts []
                                        _ (do
                                            (var done false)
                                            (for [i 2 n 2 &until done]
                                              (let [(c touched) (static (. x i) env)
                                                    known (and touched (= :boolean (type c)))]
                                                (when (not (and known (not c)))
                                                  (when (not known)
                                                    (table.insert parts (elab (. x i) env where)))
                                                  (table.insert parts (elab (. x (+ i 1)) env where))
                                                  (when known (set done true)))))
                                            (when (not done)
                                              (table.insert parts (elab (. x (+ n 1)) env where))))
                                        n (length parts)
                                        branches (fcollect [i 2 n 2]
                                                   (. parts i))
                                        _ (table.insert branches (. parts n))
                                        t (accumulate [t (. branches 1 :type) _ b (ipairs branches)]
                                            (or (and t (join t b.type))
                                                (fail where
                                                      "if branches have unrelated types")))]
                                    (if (= n 1) (. parts 1)
                                        (branch (fcollect [i 1 (- n 1) 2]
                                                  (expect (. parts i) BOOL where "if condition"))
                                                branches t where "if branch"))))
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
                                  (let [given []]
                                    (each [i a (ipairs args)]
                                      (scalars (fit a (. h.params i :type) where op)
                                               #(table.insert given $1)))
                                    {:op :call :name op :args given :type h.type :at where}))
                                ;; After helpers, so a helper may use these names.
                                (= op "*") (product x env where)
                                (or (= op :min) (= op :max)) (extreme op x env where)
                                (= op :count) (tally x env where)
                                (= op :first) (first-index x env where)
                                (= op :push) (push x env where)
                                (= op :remove) (remove x env where)
                                (= op :find) (find x env where)
                                (= op :length)
                                (do
                                  (when (not= n 1) (fail where "length takes one queue"))
                                  {: op :args [(queue-arg x env where op)] :type INT :at where})
                                (fail where
                                      (.. "operation " op
                                          " is not allowed in a machine expression"))))
                          (and (sequence? x) (= 0 (length x)))
                          {:op :queue :args [] :type EMPTY :at where}
                          (and (record? x) (next x))
                          (let [items {} fields []]
                            (each [_ [k v] (ipairs (kv-pairs x))]
                              (let [e (elab v env where)]
                                (tset items k e)
                                (table.insert fields {:name k :type e.type})))
                            (fields-node items {:kind :record : fields} where))
                          (fail where
                                "tables and sequences are not expressions here"))
               t (fail where (.. "unsupported value of type " t))))))
    ;; ----- Declarations -------------------------------------------------------

    (var fields-form nil)

    (fn type-form [x where ?env]
      (if (sym? x)
          (case (tostring x)
            :int INT
            :bool BOOL
            :str STR
            name (or (?. ?env :records name) (fail where (.. "unknown type " name))))
          (and ?env (record? x) (next x))
          {:kind :record :fields (fields-form x where :record ?env)}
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
            :array (do
                     (when (not ?env) (fail where "arrays are not allowed here"))
                     (when (not= 3 (length x)) (fail where "array takes a size and a type"))
                     (let [names (. x 2)
                           keys (when (and (list? names) (= :enum (tostring (. names 1))))
                                  (. (type-form names where) :values))
                           size (if keys (length keys)
                                    (constant names ?env :int where "array size"))]
                       (when (< size 1) (fail where "array size must be positive"))
                       {:kind :array : size : keys :of (type-form (. x 3) where ?env)}))
            :set-of (do
                      (when (not ?env) (fail where "sets are not allowed here"))
                      (let [names (fcollect [i 2 (length x)] (. x i))]
                        (when (or (= 0 (length names))
                                  (accumulate [bad false _ v (ipairs names)] (or bad (not= :string (type v)))))
                          (fail where "set-of needs keywords"))
                        (let [keys (sorted-unique names)]
                          {:kind :array :size (length keys) : keys :of BOOL})))
            :queue (do
                     (when (not ?env) (fail where "queues are not allowed here"))
                     (when (not= 2 (length x)) (fail where "queue takes one type"))
                     (let [of (type-form (. x 2) where ?env)]
                       (each [_ t (ipairs (if (= of.kind :record) (icollect [_ f (ipairs of.fields)] f.type) [of]))]
                         (when (or (= t.kind :array) (= t.kind :record) (= t.kind :queue))
                           (fail where "queue items are scalars or records of scalars")))
                       (when (= of.kind :option) (fail where "queue items cannot be options"))
                       {:kind :queue : of}))
            name (fail where (.. "unknown type constructor " name)))
          (fail where "malformed type")))

    (set fields-form (fn [tbl where what ?env]
      (when (not (record? tbl))
        (fail where (.. what " must be a table of field types")))
      (icollect [_ [k v] (ipairs (kv-pairs tbl))]
        (do
          (when (= k :type)
            (fail where "the field name type is reserved for the input tag and the output tag"))
          {:name k :type (type-form v (at tbl where) ?env)}))))

    (fn typed-params [seq where ?env]
      (when (not (sequence? seq))
        (fail where "parameters must be a [name type ...] sequence"))
      (when (not= 0 (% (length seq) 2))
        (fail where "parameters come in name/type pairs"))
      (fcollect [i 1 (length seq) 2]
        {:name (sym-name (. seq i) where :parameter)
         :type (type-form (. seq (+ i 1)) where ?env)}))

    (fn by-name [fields]
      (collect [_ f (ipairs fields)] f.name f.type))

    (fn record-form [tbl env where what ?decl]
      "Assignments to scalar fields, sorted. ?decl replaces the state fields."
      (when (not (record? tbl))
        (fail where (.. what " must be a record literal")))
      (let [out []]
        (each [_ [k v] (ipairs (kv-pairs tbl))]
          (let [t (. (or ?decl env.state-decl) k)]
            (when (not t)
              (fail where (if (and (not ?decl) (. check-only k))
                              (.. what " sets " k ", which exists only while checking")
                              (.. what " sets undeclared field " k))))
            (let [value (fit (elab v env where) t where (.. "field " k))]
              (flatten k t
                (fn [field _ path]
                  (let [e (accumulate [e value _ i (ipairs path)] (. e.items i))]
                    ;; An element copied from itself is an unmentioned field.
                    (when (not (and (not ?decl) (< 0 (length path)) (= e.op :state) (= e.field field)))
                      (table.insert out {: field :value e}))))))))
        (table.sort out #(< $1.field $2.field))
        out))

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

    ;; ----- Outputs ------------------------------------------------------------

    (fn emit-form? [x]
      (and (list? x) (sym? (. x 1))
           (case (tostring (. x 1)) :emit true :when true :for true _ false)))

    (fn before-emits [form]
      "The length of an action form without its trailing emit forms."
      (var n (length form))
      (while (emit-form? (. form n)) (set n (- n 1)))
      n)

    (fn emits [form env outer]
      "The trailing emit forms in order, or nil when no output is declared.
       An omitted option is recorded as an explicit absence. An enclosing when
       becomes the emission's condition, and a for repeats its emissions."
      (let [out []]
        (fn emission [e env where conditions]
                  (let [kind (. e 2)
                        decl (. (or env.outputs {}) kind)]
                    (when (not decl)
                      (fail where (.. "emit uses undeclared output " (tostring kind))))
                    (when (> (length e) 3)
                      (fail where "emit takes an output kind and a record"))
                    (let [fields (record-form (or (. e 3) {}) env where
                                              (.. "emit " kind) decl)
                          given (collect [_ f (ipairs fields)] f.field true)]
                      (each [name t (pairs decl)]
                        (flatten name t
                          (fn [name t]
                            (when (not (. given name))
                              (when (not= t.kind :option)
                                (fail where (.. "emit " kind " must set field " name)))
                              (table.insert fields {:field name
                                                    :value {:op :none :type t :at where}})))))
                      (table.sort fields #(< $1.field $2.field))
                      (let [guard (conjoin conditions where)
                            always (and (= guard.op :lit) (= guard.value true))
                            never (and (= guard.op :lit) (= guard.value false))]
                        (when (not never)
                          (table.insert out {: kind : fields :when (when (not always) guard)}))))))
        (fn visit [form first env outer conditions]
          (when (< (length form) first) (fail outer "expected an emit form"))
          (for [i first (length form)]
            (let [e (. form i)
                  where (at e outer)]
              (case (and (emit-form? e) (tostring (. e 1)))
                :emit (emission e env where conditions)
                :when (visit e 3 env where
                             (with conditions (expect (elab (. e 2) env where) BOOL where :when)))
                :for (ranges (. e 2) env where #(visit e 3 $1 where conditions))
                _ (fail where "expected an emit form")))))
        (when (< (before-emits form) (length form))
          (visit form (+ 1 (before-emits form)) env outer []))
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

    (fn action-name [x env where]
      (if (sequence? x) (label x env where "action name")
          (sym-name x where "action name")))

    (var decide nil)

    (fn decide-all [form first env conditions outer add]
      (when (< (length form) first)
        (fail outer (.. (tostring (. form 1)) " needs a body")))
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
                         (add {:name (action-name (. form 2) env where)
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
               :for (ranges (. form 2) env where
                            #(decide-all form 3 $1 conditions where add))
               _ (fail where "on accepts only action, choose, let and for")))))

    (fn build [name stmts ?extra]
      "Elaborate the statements, with those of a checking block when given."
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
            declared-helpers {}
            names {}
            input-kinds {}
            output-kinds {}
            ;; What a checking block adds.
            ghost {}
            events {}
            assumes {}
            tracks {}]
        (fn claim! [n w what]
          (when (. names n) (fail w (.. "duplicate name " n)))
          (tset names n what))

        ;; Unroll machine-level for forms, remembering each copy's constants.
        (local rows [])
        (local records {})
        (fn scope [consts] {:vars {} : helpers : consts : records})
        (fn unroll [s consts outer extra]
          (let [w (at s outer)]
            (when (not (and (list? s) (sym? (. s 1))))
              (fail w "expected a machine statement"))
            (if (loop? s)
                (do
                  (when (< (length s) 3) (fail w "for needs a body"))
                  (ranges (. s 2) (scope consts) w
                    (fn [env]
                      (for [i 3 (length s)]
                        (let [head (and (list? (. s i)) (tostring (. s i 1)))]
                          (when (not (or (= head :input) (= head :action) (= head :on)
                                         (= head :invariant) (= head :for) (= head :output)
                                         (and extra (or (= head :assume) (= head :track)))))
                            (fail (at (. s i) w)
                                  (.. "for accepts only input, output, action, on, invariant and for"
                                      (if extra ", and assume and track while checking" ""))))
                          (unroll (. s i) env.consts w extra))))))
                (table.insert rows {: s :env (scope consts) : w : extra}))))

        (var constants {})
        (fn collect-rows [stmts extra]
          (each [_ s (ipairs stmts)]
            (if (and (list? s) (sym? (. s 1)) (= :const (tostring (. s 1))))
                (let [w (at s where)
                      cname (sym-name (. s 2) w "constant name")
                      v (pick-values 1 (static (. s 3) (scope constants)))]
                  (when (or (not= 3 (length s)) (= v nil))
                    (fail w "const takes a name and a constant int or bool"))
                  (when (or (= cname :nil) (string.find cname "[.&]"))
                    (fail w (.. "const cannot bind " cname)))
                  (when (not= nil (. constants cname))
                    (fail w (.. "duplicate constant " cname)))
                  (set constants (rebind constants cname v)))
                (unroll s constants where extra))))
        (collect-rows stmts false)
        ;; After the machine's own statements, which therefore come first below.
        (collect-rows (or ?extra []) true)

        (fn without [consts params]
          "Constants visible beside params, which hide them."
          (accumulate [out consts _ p (ipairs params)] (rebind out p.name nil)))

        ;; Generated lookups join the helpers just before their first use.
        (local lifted {})
        (fn lift [key base build]
          (when (not (. lifted key))
            (var k 1)
            (var name base)
            (while (or (. names name) (. helpers name))
              (set k (+ k 1))
              (set name (.. base "-" k)))
            (let [h (build name)]
              (claim! name h.at :helper)
              (tset helpers name h)
              (table.insert m.helpers h)
              (tset lifted key name)))
          (. lifted key))

        (fn sorted-fields [fields where what]
          (doto (flat-fields fields where what) (table.sort #(< $1.name $2.name))))

        ;; Declarations first, so statements may appear in any order. A record
        ;; may use the records above it.
        (each [_ {: s : env : w} (ipairs rows)]
          (when (= :record (tostring (. s 1)))
            (let [name (sym-name (. s 2) w "record name")]
              (when (not= 3 (length s)) (fail w "record takes a name and a table of field types"))
              (when (or (. records name) (= name :int) (= name :bool) (= name :str))
                (fail w (.. "duplicate type " name)))
              (tset records name {:kind :record :fields (fields-form (. s 3) w :record env)}))))
        (var declared nil)
        (var ghost-fields nil)
        (each [_ {: s : env : w : extra} (ipairs rows)]
          (do
            (case (tostring (. s 1))
              (where :state extra)
              (do
                (when ghost-fields (fail w "duplicate state declaration while checking"))
                (set ghost-fields (fields-form (. s 2) w :state env))
                (each [_ f (ipairs ghost-fields)] (tset ghost f.name f.type)))
              :state (do
                       (when m.state (fail w "duplicate state declaration"))
                       (set m.state (fields-form (. s 2) w :state env)))
              :input (let [kind (label (. s 2) env w "input kind")]
                       (when (not= :string (type kind))
                         (fail w "input kind must be a keyword"))
                       (when (. input-kinds kind)
                         (fail w (.. "duplicate input " kind)))
                       (let [fields (fields-form (or (. s 3) {}) w :input env)]
                         (each [_ f (ipairs (flat-fields fields w "input field"))]
                           (when (= f.type.kind :queue)
                             (fail w (.. "input field " f.name " is a queue; send one item at a time"))))
                         (tset input-kinds kind (by-name fields))
                         (when extra (tset events kind true))
                         (table.insert m.inputs {: kind :fields (sorted-fields fields w "input field")})))
              (where :output extra) (fail w "a checking block declares no outputs")
              :output (let [kind (label (. s 2) env w "output kind")]
                        (when (not= :string (type kind))
                          (fail w "output kind must be a keyword"))
                        (when (. output-kinds kind)
                          (fail w (.. "duplicate output " kind)))
                        (let [declared (fields-form (or (. s 3) {}) w :output env)
                              fields (sorted-fields declared w "output field")]
                          (tset output-kinds kind (by-name declared))
                          ;; Absent, not empty, in a machine without outputs.
                          (set m.outputs (or m.outputs []))
                          (table.insert m.outputs {: kind : fields})))
              _ nil)))
        (when (not m.state) (fail where "missing state declaration"))
        (set declared (by-name m.state))
        (each [_ f (ipairs (or ghost-fields []))]
          (when (. declared f.name)
            (fail where (.. "state field " f.name " is declared both by the machine and while checking")))
          (tset declared f.name f.type)
          (table.insert m.state f))
        (set m.state (sorted-fields m.state where "state field"))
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
        (let [state-decl declared]
          (fn action-env [kind who w env extra]
            (let [input (. input-kinds kind)]
              (when (not input)
                (fail w (.. who " uses undeclared input " (tostring kind))))
              (when (and (= extra :action) (not (. events kind)))
                (fail w (.. who " may not handle " kind ", an input of the machine; use assume or track")))
              (when (and (= extra :rule) (. events kind))
                (fail w (.. who " needs an input of the machine, not " kind)))
              {:vars {} : helpers :state-decl (if extra ghost state-decl) :state state-decl
               : input : kind : lift :consts env.consts
               :outputs (when (and m.outputs (not extra)) output-kinds)}))

          (fn add-action [a]
            (claim! a.name a.at :action)
            (when (and m.outputs (not a.emit)) (set a.emit []))
            (table.insert m.actions a))

          (fn complete [extra fields w]
            "Check that init sets every field of its part of the machine."
            (let [given (collect [_ f (ipairs fields)] f.field true)
                  own (icollect [name t (pairs declared)]
                        (when (= extra (not= nil (. ghost name))) {: name :type t}))]
              (each [_ f (ipairs (sorted-fields own w "state field"))]
                (when (and (not (. given f.name)) (not= f.type.kind :option))
                  (fail w (.. "init must set field " f.name))))))

          (each [_ {: s : env : w} (ipairs rows)]
            (let [head (tostring (. s 1))]
              (case head
                :defn (let [hname (sym-name (. s 2) w "helper name")
                            params (typed-params (. s 3) w env)
                            _ (when (not= 4 (length s))
                                (fail w
                                      "defn takes a name, parameters and one expression"))
                            body (elab (. s 4)
                                       {:vars (by-name params) : helpers : lift
                                        :consts (without env.consts params)} w)]
                        (claim! hname w :helper)
                        (when (composite? body) (fail w "a helper returns one scalar value"))
                        (when (= body.type.kind :empty) (fail w "a helper cannot return an untyped empty queue"))
                        (tset helpers hname {: params :type body.type})
                        (tset declared-helpers hname (. helpers hname))
                        (table.insert m.helpers
                                      {:name hname
                                       :params (flat-fields params w "helper parameter")
                                       : body
                                       :type body.type
                                       :at w}))
                _ nil)))
          (var ghost-init nil)
          (each [_ {: s : env : w : extra} (ipairs rows)]
            (let [head (tostring (. s 1))]
              (case head
                :state nil
                :input nil
                :output nil
                :record nil
                :defn nil
                ;; A checking block starts its own fields from the machine's
                ;; parameters, so its init repeats no parameter list.
                :init (let [_ (when (if extra ghost-init m.init) (fail w "duplicate init"))
                            _ (when (and extra (not m.init)) (fail where "missing init"))
                            params (if extra m.params (typed-params (. s 2) w))
                            env {:vars (by-name params) : helpers : lift
                                 :state-decl (if extra ghost state-decl)
                                 :consts (without env.consts params)}
                            requires []]
                        (for [i (if extra 2 3) (- (length s) 1)]
                          (let [r (. s i)]
                            (when (not (and (list? r) (sym? (. r 1))
                                            (= :requires (tostring (. r 1)))
                                            (= 2 (length r))))
                              (fail (at r w)
                                    "init expects (requires expr) forms before its record"))
                            (table.insert requires
                                          (expect (elab (. r 2) env w) BOOL w
                                                  :requires))))
                        (let [fields (record-form (. s (length s)) env w :init)]
                          (complete extra fields w)
                          (if extra
                              (do
                                (set ghost-init true)
                                (each [_ r (ipairs requires)] (table.insert m.init.requires r))
                                (each [_ f (ipairs fields)] (table.insert m.init.fields f))
                                (table.sort m.init.fields #(< $1.field $2.field)))
                              (do
                                (set m.params params)
                                (set m.init {: requires : fields :at w})))))
                (where :assume extra)
                (let [kind (label (. s 2) env w "input kind")
                      env (action-env kind :assume w env :rule)]
                  (when (not= 3 (length s)) (fail w "assume takes an input kind and a condition"))
                  (when (not (. assumes kind)) (tset assumes kind []))
                  (table.insert (. assumes kind) (expect (elab (. s 3) env w) BOOL w :assume)))
                (where :track extra)
                (let [kind (label (. s 2) env w "input kind")
                      env (action-env kind :track w env :rule)]
                  (when (not= 3 (length s)) (fail w "track takes an input kind and a record"))
                  (when (. tracks kind) (fail w (.. "duplicate track " kind)))
                  (tset tracks kind (record-form (. s 3) env w :track)))
                :action (let [aname (action-name (. s 2) env w)
                              kind (label (. s 3) env w "input kind")
                              _ (when (not= 5 (before-emits s))
                                  (fail w
                                        "action takes a name, an input kind, a guard, a record and any emits"))
                              env (action-env kind (.. "action " aname) w env (and extra :action))]
                          (add-action {:name aname
                                       :input kind
                                       :guard (expect (elab (. s 4) env w)
                                                      BOOL w :guard)
                                       :update (record-form (. s 5) env w
                                                            :update)
                                       :emit (emits s env w)
                                       :at w}))
                :on (let [env (action-env (label (. s 2) env w "input kind") :on w env (and extra :action))]
                      (when (< (length s) 4)
                        (fail w "on takes an input kind, a condition and actions"))
                      (decide-all s 4 env
                                  [(expect (elab (. s 3) env w) BOOL w
                                           "on condition")]
                                  w add-action))
                :invariant (let [iname (if (sequence? (. s 2)) (label (. s 2) env w "invariant name")
                                           (sym-name (. s 2) w "invariant name"))
                                 env {:vars {} : helpers :state state-decl : lift
                                      :consts env.consts}]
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
          (when (and (next ghost) (not ghost-init)) (complete true [] where))
          ;; A caller keeps its promises, and the record follows every accepted
          ;; call. Neither can be seen by the machine's own expressions.
          (let [promised (collect [kind conditions (pairs assumes)] kind (conjoin conditions where))]
            (each [_ a (ipairs m.actions)]
              (when (. promised a.input)
                (set a.guard (conjoin [(. promised a.input) a.guard] a.at)))
              (when (. tracks a.input)
                (each [_ f (ipairs (. tracks a.input))] (table.insert a.update f))
                (table.sort a.update #(< $1.field $2.field)))))
          (when (= 0 (length m.actions))
            (fail where "a machine needs an action"))
          (tset surface m {:state declared :inputs input-kinds :helpers declared-helpers
                           :consts constants})
          m)))

    (fn api.elaborate [name stmts]
      "Elaborate a machine named by the symbol `name` from its statement forms.
       A checking block is elaborated too, into a second machine that
       M.checked returns. The first is built as if the block were absent, so
       it cannot depend on anything the block declares."
      (var block nil)
      (let [own (icollect [_ s (ipairs stmts)]
                  (if (and (list? s) (sym? (. s 1)) (= :checking (tostring (. s 1))))
                      (let [w (at s (at name))]
                        (when block (fail w "duplicate checking block"))
                        (when (< (length s) 2) (fail w "checking needs a statement"))
                        (set block (fcollect [i 2 (length s)] (. s i)))
                        nil)
                      s))]
        (set check-only {})
        (each [_ s (ipairs (or block []))]
          (when (and (list? s) (= :state (tostring (. s 1))) (record? (. s 2)))
            (each [k (pairs (. s 2))] (tset check-only k true))))
        (let [m (build name own)]
          (when block
            (let [checked (build name own block)]
              (M.pair m checked)))
          m)))

    (fn declarations [machine]
      "The declared names of a machine, or its flat ones if it was only read."
      (or (. surface machine)
          {:state (by-name machine.state)
           :inputs (collect [_ v (ipairs machine.inputs)] v.kind (by-name v.fields))
           :helpers {}
           :consts {}}))

    (fn companion-helpers [machine source]
      (collect [_ h (ipairs machine.helpers)]
        h.name (or (. source.helpers h.name) h)))

    ;; Companion properties use exactly the invariant expression scope.
    (fn api.predicate [machine form where]
      (let [source (declarations machine)
            env {:vars {} :helpers (companion-helpers machine source)
                 :state source.state :consts source.consts}]
        (expect (elab form env where) BOOL where :predicate)))

    ;; Extra bindings exist only for companion transition predicates.
    (fn api.transition-predicate [machine kind form where conclusion]
      (let [source (declarations machine)
            fields (. source.inputs kind)
            helpers (companion-helpers machine source)
            vars {}]
        (when (not fields) (fail where (.. "unknown input " (tostring kind))))
        (each [name t (pairs source.state)]
          (tset vars (.. "pre." name) t)
          (when conclusion (tset vars (.. "post." name) t)))
        (when conclusion
          (set vars.action STR)
          ;; How many outputs of each kind the step emitted.
          (each [_ o (ipairs (or machine.outputs []))]
            (tset vars (.. "emitted." o.kind) INT)))
        (expect (elab form {: vars : helpers : kind :input fields :consts source.consts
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
  (let [copies {}]
    (fn copy [x]
      (if (not= :table (type x)) x
          (. copies x) (. copies x)
          (let [out {}]
            (tset copies x out)
            (each [k v (pairs x)] (when (not= k :at) (tset out k (copy v))))
            out)))
    (copy x)))

(fn M.shared [roots]
  "The compound nodes the expressions `roots` use more than once, operands
   before users, and a set of them. A let name stands for one node wherever it
   appears, so a backend that evaluates these once avoids repeating the work."
  (let [uses {}
        order []
        out []]
    (fn visit [e]
      (let [n (. uses e)]
        (tset uses e (+ 1 (or n 0)))
        (when (not n)
          (each [_ a (ipairs (or e.args []))] (visit a))
          (when e.arg (visit e.arg))
          (table.insert order e))))
    (each [_ e (ipairs roots)] (visit e))
    (each [_ e (ipairs order)]
      (when (and (< 1 (. uses e)) (or e.arg (< 0 (length (or e.args [])))))
        (table.insert out e)))
    (values out (collect [_ e (ipairs out)] e true))))

(fn M.field-bound [bounds field]
  "The bound a domain gives state or input field `field`, else the one it gives
   the declaration the field came from: succ covers succ1-1, succ1-2 and so on."
  (let [given (or bounds {})]
    (or (. given field.name)
        (. given (or (. origin field) field.name))
        (let [base (string.match field.name "^(.-)%d+[%d%-]*$")]
          (and base (. given base))))))

(fn M.declared-name [field]
  "The declared name a flat field came from, without array indices."
  (or (. origin field) field.name))

(fn M.queues? [m]
  "Whether any field, output or helper of m holds a queue."
  (fn any [fields]
    (accumulate [found false _ f (ipairs fields)] (or found (= f.type.kind :queue))))
  (or (any m.state)
      (accumulate [found false _ o (ipairs (or m.outputs []))] (or found (any o.fields)))
      (accumulate [found false _ h (ipairs m.helpers)]
        (or found (= h.type.kind :queue) (any h.params)))))

(fn M.assert-printable [x]
  "Raise when shared nodes would make x too large to print as a tree."
  (let [sizes {}]
    (fn size [x]
      (if (not= :table (type x)) 1
          (or (. sizes x)
              (let [n (accumulate [n 1 _ v (pairs x)] (math.min 1e9 (+ n (size v))))]
                (tset sizes x n)
                n))))
    (when (> (size x) 5000000)
      (error "repeated let values make this machine too large to print; move one into a defn" 0))
    x))

(fn M.declared-helper? [m name]
  "Whether name is a source-declared helper of this elaborated machine."
  (not= nil (. (or (. surface m :helpers) {}) name)))

(fn M.checked [m]
  "The machine to check for m: m with its checking block, or m itself."
  (or (. checks m) m))

(fn M.shipped [m]
  "The machine that ships when m came from M.checked, or nil."
  (. ships m))

(fn M.pair [shipped checked]
  "Record that checked is shipped with a checking block, as read from two files."
  (tset checks shipped checked)
  (tset ships checked shipped)
  checked)

(fn M.erase-outputs [m]
  "The same machine without outputs, which leaves its transitions unchanged."
  (let [out (collect [k v (pairs m)] k v)]
    (tset surface out (. surface m))
    (set out.outputs nil)
    (set out.actions (icollect [_ a (ipairs m.actions)]
                       (collect [k v (pairs a)] (when (not= k :emit) (values k v)))))
    out))

(fn M.string-literals [m field]
  "String values the machine may store in state field `field`: literals its
   init and updates assign, for finite check domains."
  (let [out []
        seen {}]
    (fn walk [e]
      (when (and (= :table (type e)) (not (. seen e)))
        (tset seen e true)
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

;; Read companion forms as data and bind them to one elaborated machine.
(local f (require :fennel))
(local ir (require :lemma-machines.ir))
(local domain (require :verification.domains.domain))
(local checker (ir.new {:sym? f.sym? :list? f.list? :sequence? f.sequence?}))
(local M {})

(fn at [x] (.. x.filename ":" x.line))
(fn check [where ok message]
  (when (not ok) (error (.. where ": " message) 0))
  ok)
(fn name [x where]
  (check where (f.sym? x) (.. "expected name, got " (tostring x)))
  (tostring x))
(fn head [x where]
  (check where (f.list? x) "expected list")
  (name (. x 1) where))
(fn arity [x n]
  (check (at x) (= (length x) (+ n 1)) (.. (tostring (. x 1)) " expects " n " arguments")))

(local operators {:always 1 :eventually 1 :leads-to 2 :implies 2 :not 1 :and 0 :or 0})
(fn formula [m x outer]
  (let [where (if (f.list? x) (at x) outer)
        op (and (f.list? x) (head x where))
        count (. operators op)]
    (if count
        (do
          (if (> count 0) (arity x count)
              (check where (> (length x) 2) (.. op " needs two or more arguments")))
          {: op :at where :args (fcollect [i 2 (length x)] (formula m (. x i) where))})
        {:op :atom :at where :expr (checker.predicate m x where)})))

(fn property [m id x where]
  (let [op (and (f.list? x) (head x where))]
    (case op
      :on (do
            (arity x 3)
            (let [[_ tag condition conclusion] x]
              {:name id : tag :at (at x)
               :condition (checker.transition-predicate m tag condition (at x) false)
               :conclusion (checker.transition-predicate m tag conclusion (at x) true)}))
      :terminal (do (arity x 1)
                    {:name id :terminal (checker.predicate m (. x 2) (at x))})
      _ {:name id :body (formula m x where)})))

(fn compatible [t v]
  (case t.kind
    :int (= :integer (math.type v))
    :str (= :string (type v))
    :bool (= :boolean (type v))
    :enum (accumulate [ok false _ item (ipairs t.values)] (or ok (= v item)))))

(var extent nil)
(set extent (fn [section field t x where]
  (let [base (if (= t.kind :option) t.of t)
        params (= section :params)]
    (if (= t.kind :queue)
        (let [items (if (= t.of.kind :record) t.of.fields [{:name :item :type t.of}])
              known (collect [_ i (ipairs items)] i.name i.type)]
          (check where (and (= :table (type x)) (?. (getmetatable x) :keys)) (.. "expected queue bounds for " field))
          (set known.length {:kind :int})
          (collect [_ k (ipairs (. (getmetatable x) :keys))]
            (do
              (check where (. known k) (.. "unknown queue bound " field "." (tostring k)))
              (values k (extent section (.. field "." k) (. known k) (. x k) where)))))
        (f.list? x)
        (let [[_ lo hi] x]
          (arity x 2)
          (check where (and (= :range (head x where)) (= :int base.kind)
                            (= :integer (math.type lo)) (= :integer (math.type hi)) (<= lo hi))
                 (.. "invalid range for " field))
          (if params (fcollect [i lo hi] i) [lo hi]))
        (do
          (check where (and (f.sequence? x) (> (length x) 0) (or params (= :str base.kind)))
                 (.. "invalid extent for " field))
          (icollect [_ value (ipairs x)]
            (do
              (check where (compatible base value) (.. "invalid value for " field))
              value)))))))

(fn bounds [m section clause]
  (arity clause 1)
  (let [where (at clause)
        x (. clause 2)
        types {}
        out {}]
    (fn register [fields]
      (each [_ field (ipairs fields)]
        ;; One bound may cover every element of an array.
        (tset types (ir.declared-name field) field.type)
        (tset types field.name field.type)))
    (if (= section :input) (each [_ v (ipairs m.inputs)] (register v.fields))
        (register (. m section)))
    ;; The reader retains key order even when a repeated key overwrites a value.
    (check where (and (= :table (type x)) (?. (getmetatable x) :keys)) "expected bounds table")
    (each [_ k (ipairs (. (getmetatable x) :keys))]
      (check where (and (= :string (type k)) (. types k)) (.. "unknown field " (tostring k)))
      (check where (not (. out k)) (.. "duplicate bound " k))
      (tset out k (extent section k (. types k) (. x k) where)))
    out))

(local sections {:parameters :params :domain :state :inputs :input})
(fn environment [m form]
  (let [env {:name (name (. form 2) (at form)) :bounds {} :exclude {} :fair {} :assume []}
        tags (collect [_ v (ipairs m.inputs)] v.kind true)
        used {}
        seen {}]
    (fn read-tags [clause map value allow-empty]
      (let [where (at clause)]
        (check where (or allow-empty (> (length clause) 1)) "missing input tag")
        (fcollect [i 2 (length clause)]
          (let [tag (. clause i)]
            (check where (. tags tag) (.. "unknown input " (tostring tag)))
            (check where (not (. map tag)) (.. "duplicate input " tag))
            (tset map tag value)
            tag))))
    (for [i 3 (length form)]
      (let [x (. form i)
            op (head x (at form))
            where (at x)
            section (. sections op)]
        (when (or section (= op :after-churn) (= op :schedule))
          (check where (not (. seen op)) (.. "duplicate " op))
          (tset seen op true))
        (if section (tset env.bounds section (bounds m section x))
            (= op :stop-outside) (do (arity x 0) (set env.bounds.stop-outside true))
            (= op :after-churn) (read-tags x env.exclude true false)
            (or (= op :weak-fair) (= op :strong-fair)) (read-tags x env.fair op false)
            (= op :assume) (do (arity x 1) (table.insert env.assume (formula m (. x 2) where)))
            (= op :schedule)
            (let [[_ drain turns] x]
              (arity x 2)
              (check where (and (= :drain (head drain where)) (= :round-robin (head turns where)))
                     "expected drain and round-robin")
              (set env.schedule {:drain (read-tags drain used true true)
                                 :turns (read-tags turns used true false)}))
            (error (.. where ": unknown environment clause " op) 0))))
    (each [tag (pairs tags)]
      (when (. env.exclude tag)
        (check (at form) (not (or (. used tag) (. env.fair tag))) (.. "excluded input " tag)))
      (when env.schedule
        (check (at form) (or (. used tag) (. env.exclude tag)) (.. "unscheduled input " tag))))
    (let [(ok d) (pcall domain.build m env.bounds)]
      (check (at form) ok (tostring d))
      (set env.domain d))
    env))

(fn M.parse [m text filename]
  (let [envs {} properties {} jobs []]
    (each [_ form (f.parser text filename)]
      (let [op (head form filename)
            where (at form)
            id (name (. form 2) where)]
        (if (= op :verify)
            (let [[_ _ under checks] form]
              (arity form 3)
              (check where (= id m.name) (.. "unknown machine " id))
              (check where (and (= :under (head under where)) (= :check (head checks where))
                                (> (length checks) 1)) "expected (under name) (check name ...)")
              (arity under 1)
              (let [e (name (. under 2) where)
                    env (check where (. envs e) (.. "unknown environment " e))]
                (table.insert jobs
                  {: env :properties
                   (fcollect [i 2 (length checks)]
                     (let [key (name (. checks i) where)]
                       (let [p (check where (. properties key) (.. "unknown property " key))]
                         ;; Runs that were cut short say nothing about what happens later.
                         (check where (or (not env.domain.open) p.tag
                                          (and (= :always (?. p :body :op))
                                               (= :atom (. p.body.args 1 :op))))
                                (.. key " needs runs that stay inside the domain, so it cannot use stop-outside"))
                         p)))})))
            (do
              (check where (= 0 (length jobs)) "declaration after verify")
              (case op
                :defenvironment
                (do (check where (not (. envs id)) (.. "duplicate environment " id))
                    (tset envs id (environment m form)))
                :defproperty
                (do (arity form 2)
                    (check where (not (. properties id)) (.. "duplicate property " id))
                    (tset properties id (property m id (. form 3) where)))
                _ (error (.. where ": unknown declaration " op) 0))))))
    (check filename (> (length jobs) 0) "missing verify")
    jobs))

(fn M.transitions [m text filename]
  "The on properties some verify form checks, for evaluation inside a model."
  (let [seen {} out []]
    (each [_ job (ipairs (M.parse m text filename))]
      (each [_ p (ipairs job.properties)]
        (when (and p.tag (not (. seen p.name)))
          (tset seen p.name true)
          (table.insert out p))))
    out))

M

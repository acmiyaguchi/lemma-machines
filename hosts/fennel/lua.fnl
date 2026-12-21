;; Compile trusted v1 IR through the existing emitter with checked arithmetic.
;; The strict API validates host arguments before evaluating any expression.
(local f (require :fennel))
(local emit (require :lemma-machines.fennel))
(local M {})

(fn add [a b]
  (when (or (and (> b 0) (> a (- math.maxinteger b)))
            (and (< b 0) (< a (- math.mininteger b))))
    (error "integer overflow" 0))
  (+ a b))

(fn sub [a b]
  (when (or (and (< b 0) (> a (+ math.maxinteger b)))
            (and (> b 0) (< a (+ math.mininteger b))))
    (error "integer overflow" 0))
  (- a b))

(fn fits [t value]
  (case t.kind
    :int (= :integer (math.type value))
    :bool (= :boolean (type value))
    :str (= :string (type value))
    :enum (accumulate [ok false _ item (ipairs t.values)] (or ok (= value item)))
    :option (or (= nil value) (fits t.of value))
    :queue (and (= :table (type value))
                (= (length value) (accumulate [n 0 _ (pairs value)] (+ n 1)))
                (accumulate [ok true _ x (ipairs value)] (and ok (fits t.of x))))
    :record (and (= :table (type value))
                 (accumulate [ok true _ f (ipairs t.fields)] (and ok (fits f.type (. value f.name))))
                 (accumulate [ok true k (pairs value)]
                   (and ok (accumulate [known false _ f (ipairs t.fields)] (or known (= k f.name))))))))

(fn check [test] (when (not test) (error "malformed" 0)))

(fn shape [fields]
  (collect [_ field (ipairs fields)] field.name field.type))

(fn validate [types row tagged]
  (check (and types (= :table (type row))))
  (each [k t (pairs types)] (check (fits t (. row k))))
  (each [k (pairs row)] (check (or (. types k) (and tagged (= k :type))))))

(fn M.strict [m api]
  (let [state (shape m.state)
        inputs (collect [_ i (ipairs m.inputs)] i.kind (shape i.fields))]
    (fn wrap [op]
      (fn [s i]
        (validate state s false)
        (check (= :table (type i)))
        (validate (. inputs i.type) i true)
        (op s i)))
    {:initial (fn [...]
                (check (<= (select "#" ...) (length m.params)))
                (each [k p (ipairs m.params)] (check (fits p.type (select k ...))))
                (api.initial ...))
     :enabled (wrap api.enabled)
     :step (wrap api.step)
     :step-with-action (wrap api.step-with-action)}))

(fn M.compile [m]
  (var id 0)
  (let [builders {:list f.list :sequence f.sequence
                  :sym (fn [s] (f.sym (case s "+" :checkedAdd "-" :checkedSub _ s)))
                  :name (fn [_] (set id (+ id 1)) (f.sym (.. "local" id)))}
        body (emit.module m builders)
        factory (f.list (f.sym :fn) (f.sequence (f.sym :checkedAdd) (f.sym :checkedSub)) body)]
    (M.strict m ((f.eval (f.view factory)) add sub))))

M

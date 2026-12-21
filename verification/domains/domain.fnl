;; Enumerate domain.fnl choices for explicit-state backends. Keep nil boxed
;; until a complete record or positional argument tuple is constructed.
(local ir (require :lemma-machines.ir))
(local M {})
(local absent {})

(fn values-of [t spec name section literals]
  "The finite values of one scalar type: a list, a set of them and :optional."
  (let [optional (= t.kind :option)
        t (if optional t.of t)
        out (if optional [absent] [])
        seen {}]
    (fn add [v]
      (when (not (. seen v))
        (tset seen v true)
        (table.insert out v)))
    (if (= section :params)
        (each [_ v (ipairs (assert spec (.. "missing parameter domain " name)))]
          (add v))
        (= t.kind :bool) (do (add false) (add true))
        (= t.kind :enum) (each [_ v (ipairs t.values)] (add v))
        (= t.kind :int)
        (let [[lo hi] (assert spec (.. "missing integer domain " name))]
          (assert (and (= :integer (math.type lo)) (= :integer (math.type hi))
                       (<= lo hi)) (.. "invalid bounds for " name))
          (for [v lo hi] (add v)))
        (do
          (each [_ v (ipairs (or spec []))] (add v))
          (each [_ v (ipairs (literals))] (add v))))
    (assert (> (length out) 0) (.. "empty domain for " name))
    {:values out : seen :optional optional}))

;; A queue's domain bounds its length and each field of its items, which a
;; queue of scalars calls :item. Its values are counted but never listed.
(fn M.queue-bounds [t spec name]
  (let [[lo hi] (assert (?. spec :length) (.. "missing queue length domain " name))]
    (assert (and (= :integer (math.type lo)) (= :integer (math.type hi)) (<= 0 lo hi))
            (.. "invalid queue length for " name))
    (values lo hi (icollect [_ f (ipairs (if (= t.of.kind :record) t.of.fields
                                             [{:name :item :type t.of}]))]
                    {:name f.name :type f.type :spec (. spec f.name)}))))

(fn queue-column [t spec name]
  (let [(lo hi fields) (M.queue-bounds t spec name)
        columns (icollect [_ f (ipairs fields)]
                  (values-of f.type f.spec (.. name "." f.name) :state #[]))
        width (accumulate [n 1 _ c (ipairs columns)] (* n (length c.values)))
        record? (= t.of.kind :record)]
    (fn in? [c v] (if (= v nil) c.optional (= true (. c.seen v))))
    {:count (faccumulate [n 0 k lo hi] (+ n (faccumulate [p 1 _ 1 k] (* p width))))
     :holds? (fn [q]
               (and (<= lo (length q) hi)
                    (accumulate [ok true _ x (ipairs q)]
                      (and ok (accumulate [ok true i f (ipairs fields)]
                                (and ok (in? (. columns i) (if record? (. x f.name) x))))))))}))

(fn column [m d section f]
  (let [spec (ir.field-bound (. d section) f)]
    (if (= f.type.kind :queue) (queue-column f.type spec f.name)
        (values-of f.type spec f.name section
                   #(if (= section :state) (ir.string-literals m f.name) [])))))

(fn rows [fields columns positional]
  (let [out []]
    (fn visit [i row]
      (if (> i (length fields))
          (table.insert out (collect [k v (pairs row)] k v))
          (let [k (if positional i (. fields i :name))]
            (each [_ v (ipairs (. columns i :values))]
              (tset row k (if (= v absent) nil v))
              (visit (+ i 1) row)))))
    (visit 1 (if positional {:n (length fields)} {}))
    out))

;; The Cartesian product can exceed a Lua integer even for a small
;; reachable graph. Keep the exact count as decimal text once it does.
(fn multiply-size [size width]
  (if (and (= :number (type size)) (<= size (// math.maxinteger width)))
      (* size width)
      (let [digits (tostring size)
            result []]
        (var carry 0)
        (for [i (length digits) 1 -1]
          (let [p (+ carry (* width (tonumber (digits:sub i i))))]
            (table.insert result (% p 10))
            (set carry (// p 10))))
        (.. (if (> carry 0) carry "") (string.reverse (table.concat result))))))

(fn M.build [m d]
  (fn columns [section fields]
    (icollect [_ f (ipairs fields)] (column m d section f)))
  (let [state (columns :state m.state)
        inputs []
        params (rows m.params (columns :params m.params) true)]
    (each [_ variant (ipairs m.inputs)]
      (each [_ row (ipairs (rows variant.fields (columns :input variant.fields) false))]
        (set row.type variant.kind)
        (table.insert inputs row)))
    ;; With stop-outside a run may leave the domain. The step that leaves is
    ;; checked, and the state it reaches is not explored further.
    {: params : inputs : state : absent :open (= true d.stop-outside)
     :size (accumulate [n 1 _ c (ipairs state)] (multiply-size n (or c.count (length c.values))))
     :contains? (fn [s]
                  (accumulate [ok true i f (ipairs m.state)]
                    (let [v (. s f.name)
                          c (. state i)]
                      (and ok (if (= v nil) c.optional c.holds? (c.holds? v) (= true (. c.seen v)))))))}))

M

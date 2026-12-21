;; Enumerate domain.fnl choices for explicit-state backends. Keep nil boxed
;; until a complete record or positional argument tuple is constructed.
(local ir (require :lemma-machines.ir))
(local M {})
(local absent {})

(fn column [m d section f]
  (let [spec (if (= section :state) (ir.state-bound d.state f.name)
                 (. (or (. d section) {}) f.name))
        optional (= f.type.kind :option)
        t (if optional f.type.of f.type)
        out (if optional [absent] [])
        seen {}]
    (fn add [v]
      (when (not (. seen v))
        (tset seen v true)
        (table.insert out v)))
    (if (= section :params)
        (each [_ v (ipairs (assert spec (.. "missing parameter domain " f.name)))]
          (add v))
        (= t.kind :bool) (do (add false) (add true))
        (= t.kind :enum) (each [_ v (ipairs t.values)] (add v))
        (= t.kind :int)
        (let [[lo hi] (assert spec (.. "missing integer domain " f.name))]
          (assert (and (= :integer (math.type lo)) (= :integer (math.type hi))
                       (<= lo hi)) (.. "invalid bounds for " f.name))
          (for [v lo hi] (add v)))
        (do
          (each [_ v (ipairs (or spec []))] (add v))
          (when (= section :state)
            (each [_ v (ipairs (ir.string-literals m f.name))] (add v)))))
    (assert (> (length out) 0) (.. "empty domain for " f.name))
    {:values out : seen :optional optional}))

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
    {: params : inputs : state : absent
     :size (accumulate [n 1 _ c (ipairs state)] (multiply-size n (length c.values)))
     :contains? (fn [s]
                  (accumulate [ok true i f (ipairs m.state)]
                    (let [v (. s f.name)
                          c (. state i)]
                      (and ok (if (= v nil) c.optional (= true (. c.seen v)))))))}))

M

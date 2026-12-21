;; Constants, for and arrays exist only while elaborating. Each form must give
;; the scalar machine a reader would write by hand.
(local fennel (require :fennel))
(local ir (require :lemma-machines.ir))
(local expand (require :lemma-machines.expand))
(local interp (require :verification.reference.interpreter))

(fn wrap [body]
  (.. "(import-macros {: defmachine} :lemma-machines.macros)\n(defmachine m\n" body ")\n"))
(fn parse [body] (assert (interp.parse (wrap body) "m.fnl")))
(fn same [surface handwritten]
  (assert.are.same (ir.strip-locations (parse handwritten)) (ir.strip-locations (parse surface))))
(fn rejects [body pattern]
  (let [(m err) (interp.parse (wrap body) "m.fnl")]
    (assert.is_nil m (.. "accepted: " body))
    (assert.truthy (string.find err pattern 1 true) err)
    (assert.truthy (string.find err "^m%.fnl:%d+: ") err)))

(local ARRAY "(state {:a (array 3 int) :x int}) (input :go {:i int :v int}) (init [] {:a 0 :x 0})\n")
(local FLAT "(state {:a1 int :a2 int :a3 int :x int}) (input :go {:i int :v int})
  (init [] {:a1 0 :a2 0 :a3 0 :x 0})\n")
(fn both [surface handwritten] (same (.. ARRAY surface) (.. FLAT handwritten)))

(describe "fixed ranges"
  (fn []
    (it "unroll inputs, actions and invariants with computed names"
      (fn []
        (same "(const n 2) (state {:x int}) (init [] {:x n})
               (for [i 1 n j 1 n :when (not= i j)]
                 (input [:move i :to j])
                 (action [:do-move i :to j] [:move i :to j] (= state.x i) {:x j}))
               (for [i 1 n] (invariant [:not i] (not= state.x (+ i n))))"
              "(state {:x int}) (init [] {:x 2})
               (input :move-1-to-2) (input :move-2-to-1)
               (action do-move-1-to-2 :move-1-to-2 (= state.x 1) {:x 2})
               (action do-move-2-to-1 :move-2-to-1 (= state.x 2) {:x 1})
               (invariant not-1 (not= state.x 3)) (invariant not-2 (not= state.x 4))")))
    (it "contribute one operand per element to and/or, or their neutral value"
      (fn []
        (both "(action a :go (and (> input.v 0) (for [i 1 3 :when (not= i 2)] (= (at state.a i) 0)))
                 {:x (if (or (for [i 1 3] (= (at state.a i) i))) 1 2)})
               (action b :go (and (for [i 1 0] false)) {})
               (action c :go (or (for [i 1 0] true)) {})"
              "(action a :go (and (> input.v 0) (= state.a1 0) (= state.a3 0))
                 {:x (if (or (= state.a1 1) (= state.a2 2) (= state.a3 3)) 1 2)})
               (action b :go true {}) (action c :go false {})")))
    (it "select static branches, so an index may be meaningless in the other"
      (fn []
        (both "(action s :go true {:a (for [i 1 3] (if (< i 3) (at state.a (+ i 1)) input.v))})"
              "(action s :go true {:a1 state.a2 :a2 state.a3 :a3 input.v})")
        (both "(on :go true (for [i 1 2] (let [next (+ i 1)]
                 (action [:s i] (= state.x i) {:x (at state.a next)}))))"
              "(action s-1 :go (= state.x 1) {:x state.a2})
               (action s-2 :go (= state.x 2) {:x state.a3})")))
    (it "obey ordinary scoping"
      (fn []
        ;; A parameter hides a constant and an index hides both.
        (same "(const n 5) (state {:x int}) (input :go) (init [n int] {:x n})
               (defn f [n int] (+ n 1)) (action a :go true {:x (let [n state.x] (f n))})"
              "(state {:x int}) (input :go) (init [n int] {:x n})
               (defn f [n int] (+ n 1)) (action a :go true {:x (f state.x)})")))))

(describe "arrays"
  (fn []
    (it "become scalar fields that updates mention only when they change"
      (fn []
        (both "(action a :go true {:a (put state.a 2 input.v)})
               (action b :go true {:a 7})
               (action c :go true {:a state.a})"
              "(action a :go true {:a2 input.v})
               (action b :go true {:a1 7 :a2 7 :a3 7})
               (action c :go true {})")
        (same "(state {:a (array 2 (array 2 int))}) (input :go) (init [] {:a (for [i 1 2] (for [j 1 2] (+ i j)))})
               (action t :go true {:a (for [i 1 2] (for [j 1 2] (at (at state.a j) i)))})
               (action r :go true {:a (put state.a 1 (at state.a 2))})"
              "(state {:a1-1 int :a1-2 int :a2-1 int :a2-2 int}) (input :go)
               (init [] {:a1-1 2 :a1-2 3 :a2-1 3 :a2-2 4})
               (action t :go true {:a1-2 state.a2-1 :a2-1 state.a1-2})
               (action r :go true {:a1-1 state.a2-1 :a1-2 state.a2-2})")))
    (it "read a computed index through one helper and write it element by element"
      (fn []
        (both "(action a :go true {:x (at state.a input.i 9)})
               (action b :go true {:a (put state.a input.i input.v)})"
              "(defn at-3 [index int fallback int v1 int v2 int v3 int]
                 (if (= index 1) v1 (= index 2) v2 (= index 3) v3 fallback))
               (action a :go true {:x (at-3 input.i 9 state.a1 state.a2 state.a3)})
               (action b :go true {:a1 (if (= input.i 1) input.v state.a1)
                                   :a2 (if (= input.i 2) input.v state.a2)
                                   :a3 (if (= input.i 3) input.v state.a3)})")))
    (it "use the fallback, or leave the array alone, outside the range"
      (fn []
        (let [m (fennel.eval (wrap (.. ARRAY "(action a :go (= input.v 0) {:x (at state.a input.i 9)})
                                              (action b :go (not= input.v 0) {:a (put state.a input.i input.v)})"))
                             {:filename "m.fnl"})
              s {:a1 5 :a2 6 :a3 7 :x 0}]
          (each [i want (pairs {-1 9 0 9 1 5 2 6 3 7 4 9})]
            (assert.are.equal want (. (m.step s {:type :go : i :v 0}) :x)))
          (each [_ i (ipairs [0 4])]
            (assert.are.same s (m.step s {:type :go : i :v 8})))
          (assert.are.same {:a1 5 :a2 6 :a3 8 :x 0} (m.step s {:type :go :i 3 :v 8})))))
    (it "compare element by element"
      (fn []
        (both "(action a :go (= state.a (put state.a 1 0)) {})
               (action b :go (not= state.a (for [i 1 3] i)) {})"
              "(action a :go (and (= state.a1 0) (= state.a2 state.a2) (= state.a3 state.a3)) {})
               (action b :go (not (and (= state.a1 1) (= state.a2 2) (= state.a3 3))) {})")))
    (it "hold options and enums, and choose helper names that are free"
      (fn []
        (let [m (parse "(state {:o (array 2 (option int)) :e (array 2 (enum :up :down))}) (input :go {:i int})
                        (init [] {:e :up}) (defn at-2 [x int] x)
                        (action a :go (= (at state.e input.i :down) :up)
                          {:o (for [i 1 2] (at state.o input.i nil))})")
              h (interp.load m)]
          (assert.are.same [:at-2 :at-2-2 :at-2-3] (icollect [_ h (ipairs m.helpers)] h.name))
          (assert.are.same {:o1 4 :o2 4 :e1 :down :e2 :up}
                           (pick-values 1 (interp.step h {:o2 4 :e1 :down :e2 :up} {:type :go :i 2})))
          (assert.are.same [] (interp.enabled h {:e1 :down :e2 :up} {:type :go :i 1}))
          (assert.are.same [] (interp.enabled h {:e1 :up :e2 :up} {:type :go :i 3})))))
    (it "print as an equal scalar machine"
      (fn []
        (let [m (parse (.. ARRAY "(action a :go true {:x (at state.a input.i 9)})"))]
          (assert.are.same (ir.strip-locations m)
                           (ir.strip-locations (assert (interp.parse (expand.machine m) "e.fnl")))))))
    (it "reject bad sizes, indices, names and uses at their source line"
      (fn []
        (fn bad [body pattern] (rejects (.. ARRAY body) pattern))
        (bad "(action a :go true {:x (at state.a 4)})" "index 4 is outside 1 to 3")
        (bad "(action a :go true {:a (put state.a 0 1)})" "index 0 is outside 1 to 3")
        (bad "(action a :go true {:x (at state.a input.i)})" "a computed index needs a fallback")
        (bad "(action a :go true {:x (at state.x 1)})" "at expects an array, got int")
        (bad "(action a :go true {:x state.a})" "field x expects int, got (array 3 int)")
        (bad "(action a :go true {:a (for [i 1 2] i)})" "field a expects (array 3 int), got (array 2 int)")
        (bad "(action a :go true {:a true})" "field a expects int, got bool")
        (bad "(action a :go (= state.a 0) {})" "cannot compare")
        (bad "(for [i 1 input.v] (action a :go true {}))" "for bound must be a constant int")
        (bad "(for [i 1 2 :when 1] (action a :go true {}))" ":when must be a constant boolean")
        (bad "(for [i 1] (action a :go true {}))" "for needs [index low high ...]")
        (bad "(for [i 1 2] (action a :go true {}))" "duplicate name a")
        (bad "(for [i 1 2] (init [] {}))" "for accepts only input, action, on, invariant and for")
        (bad "(action [:a state.x] :go true {})" "action name part must be a constant int")
        (bad "(const k state.x) (action a :go true {})" "const takes a name and a constant int or bool")
        (bad "(const k 1) (const k 2) (action a :go true {})" "duplicate constant k")
        (rejects "(state {:a (array 0 int)}) (input :go) (init [] {}) (action a :go true {})" "array size must be positive")
        (rejects "(state {:a (array 1 int) :a1 int}) (input :go) (init [] {:a 0 :a1 0}) (action a :go true {})"
                 "state field a1 is declared twice after expanding arrays")
        (rejects "(state {:x int}) (input :go {:a (array 2 int)}) (init [] {:x 0}) (action a :go true {})"
                 "arrays are allowed only in state fields")))))

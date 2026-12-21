;; on, choose and let must rewrite to exactly the plain actions a reader would
;; write by hand. Handwritten expansions and a separate walk over the source
;; tree supply the expectations, because both backends share the elaborator.
(local fennel (require :fennel))
(local ir (require :lemma-machines.ir))
(local expand (require :lemma-machines.expand))
(local interp (require :verification.reference.interpreter))
(local proc (require :verification.lib.proc))

(fn source [body]
  (.. "(import-macros {: defmachine} :lemma-machines.macros)\n(defmachine m\n"
      "(state {:n int :p bool :q bool :note (option str)})\n"
      "(input :tick {:by int :r bool})\n(input :other {})\n"
      "(init [] {:n 0 :p false :q false})\n" body ")\n"))
(fn parse [text] (assert (interp.parse text "m.fnl")))
(fn plain [text] (ir.strip-locations (parse text)))
(fn same [surface handwritten]
  (assert.are.same (plain (source handwritten)) (plain (source surface))))
(fn rejects [body pattern]
  (let [(m err) (interp.parse (source body) "m.fnl")]
    (assert.is_nil m (.. "accepted: " body))
    (assert.truthy (string.find err pattern 1 true) err)
    (assert.truthy (string.find err "^m%.fnl:%d+: ") err)))
(fn compile [text] (fennel.eval text {:filename "m.fnl"}))

(describe "decision trees"
  (fn []
    (it "negates earlier branches in order"
      (fn []
        (same "(on :tick state.p (choose (= input.by 1) (action a {:n 1})
                 (not state.q) (action b {:n 2}) (> input.by 3) (action c {:n 3})
                 :else (action d {})))"
              "(action a :tick (and state.p (= input.by 1)) {:n 1})
               (action b :tick (and state.p (not= input.by 1) (not state.q)) {:n 2})
               (action c :tick (and state.p (not= input.by 1) state.q (> input.by 3)) {:n 3})
               (action d :tick (and state.p (not= input.by 1) state.q (<= input.by 3)) {})")))
    (it "leaves an unmatched input disabled without :else"
      (fn []
        (let [m (compile (source "(on :tick true (choose state.p (action a {}) state.q (action b {})))"))]
          (assert.are.same [] (m.enabled (m.initial) {:type :tick :by 0 :r false}))
          (assert.has_error #(m.step (m.initial) {:type :tick :by 0 :r false})))))
    (it "negates a compound condition as a whole"
      (fn []
        (same "(on :tick true (choose (and state.p state.q) (action a {}) :else (action b {})))"
              "(action a :tick (and state.p state.q) {})
               (action b :tick (not (and state.p state.q)) {})")))
    (it "nests choices, and gives direct actions independent guards"
      (fn []
        (same "(on :tick state.p
                 (choose input.r (choose state.q (action a {}) :else (action b {}))
                         :else (action c {}))
                 (action d input.r {}))"
              "(action a :tick (and state.p input.r state.q) {})
               (action b :tick (and state.p input.r (not state.q)) {})
               (action c :tick (and state.p (not input.r)) {})
               (action d :tick (and state.p input.r) {})")))
    (it "still reports overlap between separate actions"
      (fn []
        (let [text (source "(on :tick true (action a (>= input.by 0) {}) (action b (<= input.by 0) {}))")
              m (compile text)]
          (assert.are.same [:a :b] (m.enabled (m.initial) {:type :tick :by 0 :r false})))))
    (it "rejects malformed trees at their source line"
      (fn []
        (rejects "(on :nope true (action a {}))" "on uses undeclared input nope")
        (rejects "(on :tick true)" "on takes an input kind, a condition and actions")
        (rejects "(on :tick 1 (action a {}))" "on condition expects bool, got int")
        (rejects "(on :other true (action a (> input.by 0) {}))" "input other has no field by")
        (rejects "(on :tick true (choose state.p))" "choose needs condition/action pairs")
        (rejects "(on :tick true (choose :else (action a {})))" ":else must be the last")
        (rejects "(on :tick true (choose state.p (action a {}) :else (action b {}) state.q (action c {})))"
                 ":else must be the last")
        (rejects "(on :tick true (choose 1 (action a {})))" "choose condition expects bool, got int")
        (rejects "(on :tick true (action a :tick true {}))" "action inside on takes")
        (rejects "(on :tick true (invariant a true))" "on accepts only action, choose, let and for")
        (rejects "(on :tick true (action a {})) (action a :tick true {})" "duplicate name a")
        (rejects "(choose true (action a {}))" "unknown machine statement choose")))))

(describe "let"
  (fn []
    (it "is its definition, in guards, updates, helpers, init and invariants"
      (fn []
        (same "(defn twice [x int] (let [y (+ x x)] y))
               (action a :tick (let [z (+ input.by 1)] (< z 3)) {:n (let [z state.n w (+ z 1)] (+ w z))})
               (invariant i (let [z state.n] (>= z 0)))"
              "(defn twice [x int] (+ x x))
               (action a :tick (< (+ input.by 1) 3) {:n (+ (+ state.n 1) state.n)})
               (invariant i (>= state.n 0))")))
    (it "keeps each definition in its own scope"
      (fn []
        ;; y holds the outer x even where x is rebound.
        (same "(action a :tick true {:n (let [x 1 y (+ x 1) x 10] (+ x y))})"
              "(action a :tick true {:n (+ 10 (+ 1 1))})")
        (same "(defn f [x int] (let [y x] (let [x 5] (+ x y))))
               (action a :tick true {})"
              "(defn f [x int] (+ 5 x)) (action a :tick true {})")
        (rejects "(action a :tick true {:n (+ (let [x 1] x) x)})" "unknown name x")
        (rejects "(action a :tick true {:n (let [x y y 1] x)})" "unknown name y")))
    (it "reads one snapshot when it encloses actions"
      (fn []
        (same "(on :tick true (let [old state.n] (action a {:n (+ old 1) :p (= old 0)})))"
              "(action a :tick true {:n (+ state.n 1) :p (= state.n 0)})")))
    (it "evaluates only where the name is used"
      (fn []
        (let [m (parse (source "(on :tick true (let [big (+ input.by 1)]
                                  (choose input.r (action skip {}) :else (action use {:n big}))))"))
              h (interp.load m true)
              state {:n 0 :p false :q false}
              input {:type :tick :by math.maxinteger :r true}]
          (assert.are.equal 0 (. (interp.step h state input) :n))
          (set input.r false)
          (let [(ok err) (pcall interp.step h state input)]
            (assert.is_false ok)
            (assert.truthy (string.find err "integer overflow"))))))
    (it "type-checks unused definitions and rejects malformed bindings"
      (fn []
        (rejects "(action a :tick (let [x (+ 1 true)] true) {})" "+ expects int, got bool")
        (rejects "(action a :tick (let [x] true) {})" "let bindings come in name/value pairs")
        (rejects "(action a :tick (let [] true) {})" "let bindings come in name/value pairs")
        (rejects "(action a :tick (let (x 1) true) {})" "let bindings must be a")
        (rejects "(action a :tick (let [x 1] true false) {})" "let takes bindings and one expression")
        (rejects "(action a :tick (let [state.n 1] true) {})" "let cannot bind state.n")
        (rejects "(action a :tick (let [nil 1] true) {})" "let cannot bind nil")
        (rejects "(action a :tick (let [[x y] 1] true) {})" "let name must be a symbol")))))

;; Walk the source tree directly. Every leaf adds a distinct amount to n, so a
;; wrong branch cannot produce the right successor.
(local CONDITIONS
  [["state.p" #$1.p] ["state.q" #$1.q] ["input.r" #$2.r] ["(not state.p)" #(not $1.p)]
   ["(= input.by 1)" #(= $2.by 1)] ["(not= input.by state.n)" #(not= $2.by $1.n)]
   ["(< state.n 1)" #(< $1.n 1)] ["(>= input.by 1)" #(>= $2.by 1)]
   ["(and state.p input.r)" #(and $1.p $2.r)] ["(or state.q (> input.by state.n))" #(or $1.q (> $2.by $1.n))]])

(fn tree [random depth counter]
  (if (or (= depth 0) (= 1 (random 4)))
      (do (set counter.n (+ counter.n 1)) {:leaf counter.n})
      (= 1 (random 3))
      {:step (random 3) :body (tree random (- depth 1) counter)}
      (let [branches (fcollect [_ 1 (random 3)]
                       {:test (. CONDITIONS (random (length CONDITIONS)))
                        :body (tree random (- depth 1) counter)})]
        {: branches :other (when (= 1 (random 2)) (tree random (- depth 1) counter))})))

(fn render [t]
  (if t.leaf (.. "(action a" t.leaf " {:n (+ total " t.leaf ")})")
      t.step (.. "(let [total (+ total " t.step ")] " (render t.body) ")")
      (.. "(choose "
          (table.concat (icollect [_ b (ipairs t.branches)]
                          (.. (. b.test 1) " " (render b.body))) " ")
          (if t.other (.. " :else " (render t.other)) "") ")")))

(fn walk [t s i total]
  (if t.leaf (values (.. "a" t.leaf) (+ total t.leaf))
      t.step (walk t.body s i (+ total t.step))
      (do
        (var chosen t.other)
        (var done false)
        (each [_ b (ipairs t.branches) &until done]
          (when ((. b.test 2) s i) (set chosen b.body) (set done true)))
        (when chosen (walk chosen s i total)))))

(describe "generated decision trees"
  (fn []
    (it "agree with a direct walk of the source on both backends"
      (fn []
        (math.randomseed 59)
        (var accepted 0)
        (var refused 0)
        (for [_ 1 150]
          (let [t (tree math.random 4 {:n 0})
                ;; An on whose body is a lone choose, below one shared let.
                text (source (.. "(on :tick true (let [total state.n] " (render t) "))"))
                m (compile text)
                h (interp.load (parse text))]
            (each [_ p (ipairs [true false])]
              (each [_ q (ipairs [true false])]
                (each [_ r (ipairs [true false])]
                  (for [n 0 2]
                    (for [by 0 2]
                      (let [s {: n : p : q}
                            i {:type :tick : by : r}
                            (name total) (walk t s i n)]
                        (assert.are.same [name] (m.enabled s i) text)
                        (assert.are.same [name] (interp.enabled h s i) text)
                        (if name
                            (let [(post action) (m.step-with-action s i)]
                              (set accepted (+ accepted 1))
                              (assert.are.equal name action)
                              (assert.are.same {:n total : p : q} post)
                              (assert.are.same post (pick-values 1 (interp.step h s i))))
                            (set refused (+ refused 1)))))))))))
        ;; Both outcomes must occur often, or the comparison says little.
        (assert.is_true (> accepted 1000))
        (assert.is_true (> refused 100))))
    (it "detects a branch that forgets the earlier conditions"
      (fn []
        (let [m (compile (source "(on :tick true (action a1 state.p {:n 1}) (action a2 {:n 2}))"))
              s {:n 0 :p true :q false}
              i {:type :tick :by 0 :r false}
              t {:branches [{:test (. CONDITIONS 1) :body {:leaf 1}}] :other {:leaf 2}}]
          (assert.are.equal :a1 (pick-values 1 (walk t s i 0)))
          (assert.are_not.same [:a1] (m.enabled s i)))))))

(describe "expanded source"
  (fn []
    (it "elaborates back to the same machine"
      (fn []
        (each [_ path (ipairs [:examples/turn/machine.fnl :examples/counter/machine.fnl
                               :ir/fixtures/probe/machine.fnl :ir/fixtures/clear/machine.fnl])]
          (let [m (assert (interp.parse (proc.read path) path))
                text (expand.machine m)]
            (assert.is_nil (string.find text "(choose" 1 true))
            (assert.are.same (ir.strip-locations m) (plain text) path)))))))

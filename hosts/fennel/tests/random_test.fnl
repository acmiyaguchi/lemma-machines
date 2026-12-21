;; Random machines against an evaluator of the surface forms that shares no
;; code with the elaborator, which both the emitter and the interpreter trust.
;; RANDOM_MACHINES and RANDOM_SEED choose a longer or different run.
(local fennel (require :fennel))
(local emit (require :lemma-machines.fennel))
(local interp (require :verification.reference.interpreter))
(local mutants (require :verification.lib.mutants))
(local runner (require :verification.fixtures.runner))
(local COUNT (tonumber (or (os.getenv :RANDOM_MACHINES) 150)))
(local SEED (tonumber (or (os.getenv :RANDOM_SEED) 1)))
(local ELABORATOR "hosts/fennel/src/lemma-machines/ir.fnl")
(local {: SIZE : generator : source} (require :hosts.fennel.tests.random_source))

(fn bind [env k v] (let [out (collect [a b (pairs env)] a b)] (tset out k v) out))
(fn value [e env s i]
  (let [[op a b c d f] e
        go #(value $ env s i)
        each-of (fn [from to body visit]
                  (for [k from to] (visit k (value body (bind env a k) s i))))]
    (case op
      :q s.q :field (. env a :k)
      :push (let [out (icollect [_ x (ipairs (go a))] x)] (table.insert out {:k (go b)}) out)
      :remove (let [k (go b)] (icollect [i x (ipairs (go a))] (when (not= i k) x)))
      :length (length (go a))
      :get (case (. (go a) (go b)) x x.k _ (go c))
      :find (do (var out 0)
                (each [k x (ipairs (go b))]
                  (when (and (= out 0) (value c (bind env a x) s i)) (set out k)))
                out)
      :lit a :var (. env a) :x s.x :a s.a :in i.i :b i.b
      :let (value c (bind env a (go b)) s i)
      :every (do (var out true) (each-of b c d #(set out (and out $2))) (and out (go f)))
      :some (do (var out false) (each-of b c d #(set out (or out $2))) (or out (go f)))
      :first (do (var out nil) (each-of b c d #(when (and $2 (not out)) (set out $1))) (or out (go f)))
      :count (do (var out 0) (each-of 1 SIZE b #(when $2 (set out (+ out 1)))) out)
      :array (let [out []] (each-of 1 SIZE b #(tset out $1 $2)) out)
      :same (let [p (go a) q (go b)] (faccumulate [ok true k 1 SIZE] (and ok (= (. p k) (. q k)))))
      :bump (+ (go a) 1)
      :total (accumulate [n (go b) _ x (ipairs (go a))] (+ n x))
      :times (* a (go b))
      :min (math.min (go a) (go b) (go c)) :max (math.max (go a) (go b) (go c))
      :at (or (. (go a) (go b)) (go c))
      :put (let [xs (go a) k (go b) new (go c)] (fcollect [m 1 SIZE] (if (= m k) new (. xs m))))
      :if (if (go a) (go b) (go c))
      :and (and (go a) (go b)) :or (or (go a) (go b)) :not (not (go a))
      "+" (+ (go a) (go b)) "-" (- (go a) (go b))
      "=" (= (go a) (go b)) :not= (not= (go a) (go b))
      :< (< (go a) (go b)) :<= (<= (go a) (go b)) :> (> (go a) (go b)) :>= (>= (go a) (go b)))))

(fn flat [name xs out] (each [k x (ipairs xs)] (tset out (.. name k) x)) out)

(fn expected [g s i]
  "What the source says, as [action successor outputs], or nil when disabled."
  (when (value g.on {} s i)
    (if (value g.test {} s i)
        (let [out []
              [n when? body] g.each]
          (when (value g.send? {} s i)
            (table.insert out (flat :a (value g.sent {} s i) {:type :sent :q s.q})))
          (for [k 1 SIZE]
            (when (value when? {n k} s i)
              (table.insert out {:type :each : k :v (value body {n k} s i)})))
          [:yes (flat :a (value g.a {} s i) {:x (value g.x {} s i) :q (value g.q {} s i)}) out])
        [:no (flat :a s.a {:x (value g.other {} s i) :q s.q}) []])))

;; ----- Execution

(fn compile [m builders]
  (var n 0)
  (let [b {:sym fennel.sym :list fennel.list :sequence fennel.sequence
           :name (fn [base] (set n (+ n 1)) (fennel.sym (.. "__" base "_" n)))}]
    (each [k v (pairs (or builders {}))] (tset b k v))
    (fennel.eval (fennel.view (emit.module m b)))))

(fn elaborate [ir text]
  (let [checker (ir.new {:sym? fennel.sym? :list? fennel.list? :sequence? fennel.sequence?})
        (_ form) ((fennel.parser text "m.fnl"))]
    (checker.elaborate-form form)))

(fn observe [f ...]
  (let [(ok state action outputs) (pcall f ...)] (if ok [action state outputs] :raised)))

(fn run [ir count seed]
  "Compare count machines; returns totals and the first disagreement."
  (math.randomseed seed)
  (let [stats {:machines 0 :static 0 :queries 0 :steps 0 :differences 0}
        small #(math.random -1 4)
        three #(fcollect [_ 1 SIZE] (small))]
    (for [_ 1 count]
      (let [g (generator)
            text (source g)
            (ok m) (pcall elaborate ir text)]
        (if (not ok)
            ;; Random constants may index outside an array, which is rejected.
            (do (assert (string.find (tostring m) "is outside 1 to 3" 1 true) (.. (tostring m) "\n" text))
                (set stats.static (+ stats.static 1)))
            (let [api (compile m)
                  h (interp.load m)]
              (set stats.machines (+ stats.machines 1))
              (for [_ 1 20]
                (let [s {:x (small) :a (three) :q (fcollect [_ 1 (math.random 0 4)] {:k (small)})}
                      i {:i (small) :b (three)}
                      state (flat :a s.a {:x s.x :q s.q})
                      input (flat :b i.b {:type :go :i i.i})
                      want (or (expected g s i) :raised)
                      names (if (= want :raised) [] [(. want 1)])]
                  (set stats.queries (+ stats.queries 1))
                  (when (not= want :raised) (set stats.steps (+ stats.steps 1)))
                  (each [_ [actual enabled] (ipairs [[(observe api.step-with-action state input)
                                                      (api.enabled state input)]
                                                     [(observe interp.step h
                                                               state input)
                                                      (interp.enabled h state input)]])]
                    (let [actual (if (= actual :raised) actual
                                     (= :table (type (. actual 1))) actual actual)]
                      (when (runner.first-difference :step {:step want :enabled names}
                                                     {:step actual : enabled})
                        (set stats.differences (+ stats.differences 1))
                        (when (not stats.first)
                          (set stats.first (.. text "\n" (fennel.view {: state : input : want : actual})))))))))))))
    stats))

(describe "random machines"
  (fn []
    (local ir (require :lemma-machines.ir))
    (it "do what their source says, compiled and interpreted"
      (fn []
        (let [r (run ir COUNT SEED)]
          (assert.are.equal 0 r.differences r.first)
          (assert.is_true (> r.machines (/ COUNT 2)))
          (assert.is_true (> r.steps (/ r.queries 5))))))
    (it "expose planted rewrite bugs"
      (fn []
        (let [text (runner.read-file ELABORATOR)]
          (each [_ [from to] (ipairs
              [["(choose k value x t)) t where)" "(choose (if (= k 3) 2 k) value x t)) t where)"]
               ["(when (not= v neutral) (set decided true))" "nil"]
               ["(binary \"+\" double x INT where)" "double"]
               ["(if (= op :min) :< :>)" ":<"]
               ["(with conditions (expect (elab (. e 2) env where) BOOL where :when))" "conditions"]
               ["(set earlier (with earlier (negate c)))" "nil"]])]
            (let [broken (fennel.eval (mutants.replace-once text from to) {:filename ELABORATOR})]
              (assert.is_true (< 0 (. (run broken 60 SEED) :differences)) from))))))
    (it "report overflow at the same queries in all checked backends"
      (fn []
        (math.randomseed SEED)
        (var overflows 0)
        (let [CHECKED "(import-macros {:defmachine-checked defmachine} :lemma-machines.macros)\n"
              edges [math.maxinteger (- math.maxinteger 2) math.mininteger (+ math.mininteger 2) 0 1 3]
              edge #(. edges (math.random (length edges)))]
          (for [_ 1 (// COUNT 5)]
            (let [text (source (generator))
                  (ok m) (pcall elaborate ir text)]
              (when ok
                (let [api (fennel.eval (.. CHECKED text) {:filename "m.fnl"})
                      h (interp.load m true)]
                  (for [_ 1 20]
                    (let [state {:x (edge) :a1 (edge) :a2 (edge) :a3 (edge)
                                 :q (fcollect [_ 1 (math.random 0 3)] {:k (edge)})}
                          input {:type :go :i (edge) :b1 (edge) :b2 (edge) :b3 (edge)}
                          a (observe interp.step h state input)
                          b (observe api.step-with-action state input)
                          (ok e) (pcall api.step state input)]
                      (when (and (not ok) (= e.failure :evaluation)) (set overflows (+ overflows 1)))
                      (assert.is_nil (runner.first-difference :step {:r (if (= a :raised) a [(. a 2) (. a 1) (. a 3)])}
                                                              {:r (if (= b :raised) b [(. b 2) (. b 1) (. b 3)])})
                                     (.. text (fennel.view state) (fennel.view input))))))))))
        (assert.is_true (> overflows 50))))
    (it "do not report overflow in a named value that is not needed"
      (fn []
        (let [text "(defmachine m (state {:x int}) (input :go) (init [] {:x 0})
                     (action go :go (let [next (+ state.x 1)] (or (= state.x 9223372036854775807) (< next (+ next 1))))
                       {:x (let [next (+ state.x 1)] (if (= state.x 9223372036854775807) 0 (min next next)))}))"
              api (fennel.eval (.. "(import-macros {:defmachine-checked defmachine} :lemma-machines.macros)\n" text) {:filename "m.fnl"})
              h (interp.load (elaborate ir text) true)]
          (each [_ [x want] (ipairs [[math.maxinteger 0] [4 5]])]
            (assert.are.equal want (. (api.step {: x} {:type :go}) :x))
            (assert.are.equal want (. (interp.step h {: x} {:type :go}) :x))))))))

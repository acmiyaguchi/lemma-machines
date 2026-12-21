;; The checked macro: arguments are validated before evaluation, overflow is an
;; evaluation failure, and each failure names its class. The portable adapter
;; is a separate implementation of the same boundary.
(local fennel (require :fennel))
(local runner (require :verification.fixtures.runner))
(local interp (require :verification.reference.interpreter))
(local portable (require :hosts.fennel.lua))
(local differential (require :verification.replay.differential))
(local space (require :examples.turn.space))

(local IMPORT "(import-macros {: defmachine} :lemma-machines.macros)")
(local CHECKED "(import-macros {:defmachine-checked defmachine} :lemma-machines.macros)")

(fn load [path]
  "The checked and native modules and the portable adapter for one source."
  (let [text (runner.read-file path)
        body (if (string.find text IMPORT 1 true)
                 (let [(i j) (string.find text IMPORT 1 true)]
                   (.. (string.sub text 1 (- i 1)) (string.sub text (+ j 1))))
                 text)]
    (values (fennel.eval (.. CHECKED body) {:filename path})
            (fennel.eval (.. IMPORT body) {:filename path})
            (portable.compile (assert (interp.parse text path))))))

(fn failure [f ...]
  (let [(ok e) (pcall f ...)]
    (assert.is_false ok)
    (assert.are.equal :table (type e) (tostring e))
    (values e.failure (tostring e))))

(fn fails [class text f ...]
  (let [(kind message) (failure f ...)]
    (assert.are.equal class kind message)
    (assert.are.equal text message)))

(describe "checked step"
  (fn []
    (local (counter native) (load :examples/counter/machine.fnl))
    (local start {:count 0 :limit 3 :mode :counting})
    (it "returns what the native step returns on valid data"
      (fn []
        (assert.are.same (native.initial 3) (counter.initial 3))
        (assert.are.same native.actions counter.actions)
        (assert.are.same (native.step start {:type :add :by 1})
                         (counter.step start {:type :add :by 1}))
        (assert.are.same [(native.step-with-action start {:type :add :by 5})]
                         [(counter.step-with-action start {:type :add :by 5})])
        (assert.are.equal 1 (select "#" (counter.step start {:type :stop})))))
    (it "names each class of failure"
      (fn []
        (fails :requirement "capped-counter: init requirement 1 failed" counter.initial 0)
        (fails :disabled "capped-counter: no action accepts input add"
               counter.step start {:type :add :by 0})
        (assert.are.same [] (counter.enabled start {:type :add :by 0}))
        (fails :malformed "capped-counter: input field by expects int"
               counter.step start {:type :add})))
    (it "rejects malformed parameters, states and inputs before evaluation"
      (fn []
        (each [_ [text f a b] (ipairs
            [["parameter limit expects int" counter.initial]
             ["parameter limit expects int" counter.initial "3"]
             ["parameter limit expects int" counter.initial 3.0]
             ["too many parameters" counter.initial 3 nil]
             ["state is not a table" counter.step 1 {:type :stop}]
             ["state field limit expects int" counter.step {:count 0 :mode :counting} {:type :stop}]
             ["state field mode expects (enum :counting :stopped)" counter.step
              {:count 0 :limit 3 :mode :paused} {:type :stop}]
             ["state has undeclared field extra" counter.step
              {:count 0 :limit 3 :mode :counting :extra 1} {:type :stop}]
             ["input is not a table" counter.step start]
             ["unknown input nil" counter.step start {}]
             ["unknown input tick" counter.enabled start {:type :tick}]
             ["input field by expects int" counter.enabled start {:type :add :by true}]
             ["input field why expects (option str)" counter.step start {:type :stop :why false}]
             ["input has undeclared field by" counter.step start {:type :stop :by 1}]])]
          (if (= text "too many parameters")
              (fails :malformed (.. "capped-counter: " text) f a b)
              (fails :malformed (.. "capped-counter: " text) f (table.unpack [a b]))))))
    (it "keeps present false apart from absence"
      (fn []
        (let [(clear) (load :ir/fixtures/clear/machine.fnl)
              (_ _ adapter) (load :ir/fixtures/clear/machine.fnl)]
          (each [_ s (ipairs [{:n 7 :flag false} {:n 7}])]
            (let [(ok expected) (pcall adapter.step s {:type :clear})
                  (same actual) (pcall clear.step s {:type :clear})]
              (assert.are.equal ok same (tostring actual))
              (when ok (assert.are.same expected actual)))))))
    (it "does not mutate its arguments, even when it fails"
      (fn []
        (let [s {:count 0 :limit 3 :mode :counting}
              i {:type :add :by 0}]
          (failure counter.step s i)
          (assert.are.same start s)
          (assert.are.same {:type :add :by 0} i))))))

(describe "checked arithmetic"
  (fn []
    (local (probe native) (load :ir/fixtures/probe/machine.fnl))
    (it "reports overflow at an intermediate operation"
      (fn []
        ;; The final value fits, so the native step wraps back to it.
        (each [_ [n tag] (ipairs [[math.maxinteger :up] [math.mininteger :down]])]
          (let [s {:a n :b 1 :ready true :text ""}]
            (assert.are.same s (native.step s {:type tag}))
            (let [(kind message) (failure probe.step s {:type tag})]
              (assert.are.equal :evaluation kind)
              (assert.truthy (string.find message ": integer overflow$")))))
        (let [s {:a math.maxinteger :b 1 :ready true :text ""}]
          (assert.are.equal 0 (. (probe.step s {:type :lazy}) :a))
          (assert.are.equal :evaluation (failure probe.step s {:type :fallback :v 0})))))
    (it "accepts the exact limits and rejects one past them"
      (fn []
        (let [m (fennel.eval (.. CHECKED "(defmachine m (state {:n int}) (init [n int] {:n n})
                  (input :add {:v int}) (input :sub {:v int})
                  (action add :add true {:n (+ state.n input.v)})
                  (action sub :sub true {:n (- state.n input.v)}))"))
              lo math.mininteger hi math.maxinteger]
          (each [_ [tag a b want] (ipairs
              [[:add (- hi 1) 1 hi] [:add hi 1] [:add (+ lo 1) -1 lo] [:add lo -1]
               [:add hi lo -1] [:add lo hi -1] [:add lo lo] [:add hi 0 hi] [:add lo 0 lo]
               [:sub (+ lo 1) 1 lo] [:sub lo 1] [:sub (- hi 1) -1 hi] [:sub hi -1]
               [:sub -1 lo hi] [:sub 0 lo] [:sub lo lo 0] [:sub hi hi 0] [:sub lo 0 lo]])]
            (if want
                (assert.are.equal want (. (m.step {:n a} {:type tag :v b}) :n))
                (assert.are.equal :evaluation (failure m.step {:n a} {:type tag :v b})
                                  (.. tag " " a " " b)))))))))

(fn class [ok e]
  (if ok :ok (= :table (type e)) e.failure
      (= e "malformed") :malformed (= e "integer overflow") :evaluation
      (differential.failure (tostring e))))

(describe "checked step against the portable adapter"
  (fn []
    (it "agrees on results and failure classes over damaged and extreme data"
      (fn []
        (math.randomseed 60)
        (let [seen {}
              odd [math.maxinteger math.mininteger 0 1 -1 1.5 "" :stopped :counting true false]]
          (each [_ [path states inputs] (ipairs
              [[:examples/counter/machine.fnl
                [{:count 0 :limit 3 :mode :counting} {:count 3 :limit 3 :mode :stopped :note "x"}]
                [{:type :add :by 1} {:type :stop} {:type :stop :why "w"} {:type :reset}]]
               [:ir/fixtures/probe/machine.fnl
                [{:a 1 :b 2 :ready true :text "t"}]
                [{:type :up} {:type :down} {:type :lazy} {:type :fallback :v 1} {:type :swap}]]
               [:examples/turn/machine.fnl
                [{:phase :request :remaining 1 :disabled? false :refusals 0}] (space.inputs)]])]
            (let [(m _ adapter) (load path)]
              (fn damage [row]
                (let [out (collect [k v (pairs row)] k v)
                      keys (doto (icollect [k (pairs row)] k) (table.sort))]
                  (when (< 1 (math.random 4))
                    (tset out (if (= 1 (math.random 12)) :extra (. keys (math.random (length keys))))
                          (if (= 1 (math.random 6)) nil (. odd (math.random (length odd))))))
                  out))
              (for [_ 1 4000]
                (let [s (damage (. states (math.random (length states))))
                      i (damage (. inputs (math.random (length inputs))))]
                  (each [_ op (ipairs [:enabled :step-with-action])]
                    (let [(ok a an) (pcall (. m op) s i)
                          (same b bn) (pcall (. adapter op) s i)
                          k (class ok a)]
                      (assert.are.equal (class same b) k (runner.view [path op s i a b]))
                      (tset seen k (+ 1 (or (. seen k) 0)))
                      (when ok
                        (assert.are.same b a)
                        (assert.are.equal bn an))))))))
          ;; Every class must actually occur.
          (each [_ k (ipairs [:ok :malformed :disabled :evaluation])]
            (assert.is_true (< 20 (or (. seen k) 0)) k)))))
    (it "returns outputs after the successor"
      (fn []
        (let [(m native) (load :examples/turn-requests/machine.fnl)
              s {:phase :execute :remaining 2 :disabled? false :refusals 0}]
          (assert.are.same [(native.step s {:type :settled})] [(m.step s {:type :settled})])
          (assert.are.same [{:type :request-reply :remaining 2}]
                           (select 2 (m.step s {:type :settled}))))))))

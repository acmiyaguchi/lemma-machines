;; Standalone generation uses the shipped machine and exports named helpers.
(local fennel (require :fennel))
(local standalone (require :lemma-machines.standalone))
(local source "(defmachine sample
  (state {:x int})
  (input :go {})
  (init [] {:x 0})
  (defn bump [x int] (+ x 1))
  (defn settle [x int] (bump (bump x)))
  (defn unused [x int] (+ x 876543))
  (action go :go true {:x (settle state.x)})
  (checking
    (state {:ghost int})
    (init {:ghost 987654})
    (defn secret [x int] (+ x 3))))")
(fn form [] (let [(_ x) ((fennel.parser source))] x))

(describe "standalone generation"
  (fn []
    (it "preserves helper dependencies and matches the reference without runtime compiler access"
      (fn []
        (let [text (standalone.generate (form) [:settle])
          again (standalone.generate (form) [:settle])
          reference (fennel.eval (.. "(import-macros {: defmachine} :lemma-machines.macros) " source))
          compiled (fennel.compileString text)]
          (assert.equals text again)
          (assert.is_nil (string.find text "987654" 1 true))
          (assert.is_nil (string.find text "876543" 1 true))
          (assert.is_nil (string.find text "table.insert" 1 true))
          ;; The compiled output is loaded with no package access at all.
          (let [env (setmetatable {:require (fn [name] (error (.. "unexpected require " name)))}
              {:__index _G})
            api ((load compiled "standalone" :t env))
            initial (api.initial)
            next (api.step initial {:type :go})]
            (assert.is_nil api.enabled)
            (assert.equals 9 (api.settle 7))
            (assert.same (reference.initial) initial)
            (assert.same (reference.step initial {:type :go}) next)
            (assert.equals 2 next.x)
            (assert.is_nil next.ghost)
            (assert.equals 0 initial.x)))))
    (it "preserves both step values for machines with outputs"
      (fn []
        (let [text "(defmachine sender
                    (state {:x int}) (input :go {})
                    (output :sent {:value int})
                    (init [] {:x 1})
                    (action send :go true {:x (+ state.x 1)}
                            (emit :sent {:value state.x})))"
          (_ form) ((fennel.parser text))
          generated (standalone.generate form)
          api (fennel.eval generated)
          reference (fennel.eval (.. "(import-macros {: defmachine} :lemma-machines.macros) " text))
          (state outputs) (api.step (api.initial) {:type :go})
          (expected expected-outputs) (reference.step (reference.initial) {:type :go})]
          (assert.same {:x 2} state)
          (assert.same [{:type :sent :value 1}] outputs)
          (assert.same expected state)
          (assert.same expected-outputs outputs))))
    (it "rejects missing and checking-only helpers"
      (fn []
        (each [_ name (ipairs [:missing :secret])]
          (let [(ok err) (pcall standalone.generate (form) [name])]
            (assert.is_false ok)
            (assert.is_truthy (string.find err (.. "no shipped helper " name) 1 true))))))))

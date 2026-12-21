;; Records, named arrays and queues where the random machines do not reach:
;; diagnostics, ownership, checked calls, printing, the wire and nested finds.
(local fennel (require :fennel))
(local ir (require :lemma-machines.ir))
(local wire (require :lemma-machines.wire))
(local expand (require :lemma-machines.expand))
(local interp (require :verification.reference.interpreter))
(local mutants (require :verification.lib.mutants))
(local runner (require :verification.fixtures.runner))
(local FIXTURE "verification/fixtures/queues/machine.fnl")
(local IMPORT "(import-macros {: defmachine} :lemma-machines.macros)\n")
(local CHECKED "(import-macros {:defmachine-checked defmachine} :lemma-machines.macros)\n")

(fn machine [state init guard update]
  (string.format "(defmachine m (record line {:seq int :note (option int)})
  (state %s) (input :go {:i int :who (enum :a :b)}) (init [] %s) (action go :go %s %s))"
                 state init guard update))

(fn rejects [text message]
  (let [(m why) (interp.parse text "m.fnl")]
    (assert.is_nil m text)
    (assert.is_truthy (string.find why message 1 true) why)))

(describe "records, names and queues"
  (fn []
    (it "report misuse where it is written"
      (fn []
        (each [_ [message state init guard update] (ipairs
            [["queues cannot be compared" "{:q (queue int)}" "{:q []}" "(= state.q [])" "{}"]
             ["queue items are scalars or records of scalars" "{:q (queue (array 2 int))}" "{:q []}" "true" "{}"]
             ["push item must set seq" "{:q (queue line)}" "{:q []}" "true" "{:q (push state.q {:note 1})}"]
             ["push item has no field other" "{:q (queue line)}" "{:q []}" "true" "{:q (push state.q {:seq 1 :other 2})}"]
             ["field x expects int, got (option int)" "{:q (queue int) :x int}" "{:q [] :x 0}" "true" "{:x (at state.q 1)}"]
             ["length expects a queue" "{:x int}" "{:x 0}" "(= (length state.x) 0)" "{}"]
             ["is not one of (enum :a :b)" "{:s (set-of :a :b)}" "{:s false}" "(at state.s :c)" "{}"]
             ["needs a fallback" "{:s (set-of :a)}" "{:s false}" "(at state.s input.who)" "{}"]
             ["has no field nope" "{:head line}" "{:head {:seq 0}}" "(= state.head.nope 1)" "{}"]
             ["unknown type lines" "{:head lines}" "{}" "true" "{}"]])]
          (rejects (machine state init guard update) message))
        (rejects "(defmachine m (state {:x int}) (input :go {:q (queue int)}) (init [] {:x 0}) (action go :go true {}))"
                 "send one item at a time")))

    (it "never change the caller's queue, and share one that stays the same"
      (fn []
        (let [api (fennel.eval (.. IMPORT (machine "{:q (queue line) :r (queue int)}" "{:q [] :r []}" "true"
                                                   "{:q (remove (push state.q {:seq input.i}) 1)}")))
              q [{:seq 1} {:seq 2 :note 3}]
              s {: q :r [7]}
              t (api.step s {:type :go :i 9 :who :a})]
          (assert.are.same [{:seq 1} {:seq 2 :note 3}] q)
          (assert.are.same [{:seq 2 :note 3} {:seq 9}] t.q)
          (assert.are.equal s.r t.r))))

    (it "are validated by the checked step"
      (fn []
        (let [api (fennel.eval (.. CHECKED (machine "{:q (queue line)}" "{:q []}" "true" "{}")))
              step #(pcall api.step {:q $1} {:type :go :i 1 :who :a})]
          (assert.is_true (step [{:seq 1} {:seq 2 :note 5}]))
          (each [_ bad (ipairs [4 [1] [{:seq "x"}] [{:note 1}] [{:seq 1 :more 2}] {:x {:seq 1}} {1 {:seq 1} 3 {:seq 1}}])]
            (let [(ok e) (step bad)]
              (assert.is_false ok (fennel.view bad))
              (assert.are.equal :malformed e.failure))))))

    (it "print as source that means the same, and survive the wire as version 3"
      (fn []
        (let [m (assert (interp.parse (runner.read-file FIXTURE) FIXTURE))
              again (assert (interp.parse (expand.machine m) "again.fnl"))
              text (wire.write :ir (ir.strip-locations m))]
          (assert.are.same (ir.strip-locations m) (ir.strip-locations again))
          (assert.are.equal "(lemma-ir 3 " (text:sub 1 12))
          (assert.are.same (ir.strip-locations m) (wire.read :ir text))
          (let [fields m.state
                s {:waiting [{:seq 1} {:seq 2 :note 5}] :recent [] :last-seq 0 :next 3
                   :open-local true :open-remote false}]
            (assert.are.same s (wire.unpack-slots fields (wire.slots fields s)))
            (assert.is_true (< 0 (length (wire.slots fields s))))))))

    (it "keep nested items and outside values apart in a find"
      (fn []
        (let [path "hosts/fennel/src/lemma-machines/ir.fnl"
              state {:q [3 9 4] :lo 3 :hi 5 :at 0}]
          (fn text [condition]
            (string.format "(defmachine m (state {:q (queue int) :lo int :hi int :at int}) (input :go)
                (init [] {:q [] :lo 0 :hi 0 :at 0}) (action go :go true {:at (find [x state.q] %s)}))" condition))
          (fn answer [ir condition]
            (let [checker (ir.new {:sym? fennel.sym? :list? fennel.list? :sequence? fennel.sequence?})
                  (_ form) ((fennel.parser (text condition) "m.fnl"))]
              (. (interp.step (interp.load (checker.elaborate-form form)) state {:type :go}) :at)))
          (each [_ [condition want from to] (ipairs
              [["(= 0 (find [y state.q] (> y x)))" 2 "(+ 1 (or env.depth 0))" "1"]
               ["(and (> x state.lo) (< x state.hi))" 3
                "(tset known key (.. \"capture\" (+ 1 (length params))))" "(tset known key :capture1)"]])]
            (let [broken (fennel.eval (mutants.replace-once (runner.read-file path) from to) {:filename path})
                  api (fennel.eval (.. IMPORT (text condition)))]
              (assert.are.equal want (answer ir condition))
              (assert.are.equal want (. (api.step state {:type :go}) :at))
              (assert.are_not.equal want (answer broken condition)))))))))

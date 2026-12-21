;; Independent temporal expectations. SPEC_TLC=1 checks each verdict a second
;; way using TLC over the labelled graph, including intentional failures.
(local checker (require :verification.spec.check))
(local runner (require :verification.fixtures.runner))
(local wire (require :lemma-machines.wire))
(local tlc (= "1" (os.getenv :SPEC_TLC)))

(fn read [filename] {: filename :text (runner.read-file filename)})
(fn machine [text]
  {:text (.. "(import-macros {: defmachine} :lemma-machines.macros)\n" text)
   :filename "sample.fnl"})
(fn run [src spec]
  (checker.run src {:text spec :filename "test.spec.fnl"} tlc))

(local toggle (machine "(defmachine toggle
  (state {:on bool :done bool})
  (input :tick) (input :finish)
  (init [] {:on false :done false})
  (action tick :tick (not state.done) {:on (not state.on)})
  (action finish :finish (and state.on (not state.done)) {:done true}))"))

(describe "finite verification companions"
  (fn []
    (it "distinguishes waiting forever from eventual progress"
      (fn []
        (let [[safe wait safe2 finish stable]
              (checker.run (read "examples/progress/counter.fnl")
                           (read "examples/progress/properties.fnl") tlc)]
          (assert.are.equal 3 safe.roots)
          (assert.are.equal 9 safe.states)
          (assert.is_nil safe.hit)
          (assert.is_nil safe2.hit)
          (assert.is_nil finish.hit)
          (assert.is_nil stable.hit)
          (assert.is_false wait.hit.terminal)
          (let [events (. (wire.read :trace wait.hit.trace) :events)]
            (assert.is_true (> (length events) wait.hit.boundary))
            (for [i (+ wait.hit.boundary 1) (length events)]
              (assert.are.equal :wait (. events i :input)))
            (assert.same (. events wait.hit.boundary :post) (. events (length events) :post))))))
    (it "distinguishes a one-step success from recurrence after termination"
      (fn []
        (let [[once repeatedly]
              (run (machine "(defmachine pulse
                       (state {:phase (enum :start :pulse :end)})
                       (input :go)
                       (init [] {:phase :start})
                       (action raise :go (= state.phase :start) {:phase :pulse})
                       (action lower :go (= state.phase :pulse) {:phase :end}))")
                   "(defenvironment finite)
                    (defproperty seen (eventually (= state.phase :pulse)))
                    (defproperty repeats (always (eventually (= state.phase :pulse))))
                    (verify pulse (under finite) (check seen repeats))")]
          (assert.is_nil once.hit)
          (assert.is_true repeatedly.hit.terminal)
          (assert.are.equal 3 (length repeatedly.hit.path)))))
    (it "checks the tutorial with helpers, option fields and payloads"
      (fn []
        (let [results (checker.run (read "examples/counter/machine.fnl")
                                   (read "examples/counter/verify.fnl") tlc)]
          (assert.are.equal 3 (length results))
          (each [_ r (ipairs results)]
            (assert.are.equal 21 r.states)
            (assert.is_nil r.hit)
            (assert.same [] r.vacuous)))))
    (it "distinguishes continuous from repeated enablement and stutters at a deadlock"
      (fn []
        (let [[weak strong terminal transient]
              (run toggle "(defenvironment weak (weak-fair :finish))
               (defenvironment strong (strong-fair :finish))
               (defproperty done (eventually state.done))
               (defproperty again (always (eventually (not state.on))))
               (defproperty seen (eventually state.on))
               (verify toggle (under weak) (check done))
               (verify toggle (under strong) (check done again seen))")]
          (assert.is_false weak.hit.terminal)
          (assert.is_nil strong.hit)
          (assert.is_true terminal.hit.terminal)
          (assert.is_nil transient.hit))))
    (it "reports impossible assumptions and unreachable leads-to triggers"
      (fn []
        (let [[none vacuous reply]
              (run toggle "(defenvironment never (assume (always state.on)))
               (defenvironment ticking (assume (always (not state.done))))
               (defproperty start (always state.on))
               (defproperty no-request (leads-to state.done false))
               (defproperty reply (leads-to state.on state.done))
               (verify toggle (under never) (check start))
               (verify toggle (under ticking) (check no-request reply))")]
          (assert.same [1] none.missing)
          (assert.is_nil vacuous.hit)
          (assert.are.equal 1 (length vacuous.vacuous))
          (assert.same [] reply.vacuous)
          (assert.is_false reply.hit.terminal))))
    (it "resets the scheduler at every post-churn root and records the cut"
      (fn []
        (let [[always initial]
              (run toggle "(defenvironment suffix (after-churn :finish)
                              (schedule (drain) (round-robin :tick)))
               (defenvironment initial (schedule (drain :finish) (round-robin :tick)))
               (defproperty alive (not state.done))
               (defproperty finishes (eventually (always state.done)))
               (verify toggle (under suffix) (check alive))
               (verify toggle (under initial) (check finishes))")]
          (assert.are.equal 3 always.roots)
          (assert.are.equal 3 always.hit.start)
          (assert.is_true always.hit.terminal)
          (assert.are.equal 1 initial.roots)
          (assert.is_nil initial.hit))))
    (it "distinguishes recurrent truth, permanent truth and a single observation"
      (fn []
        (let [[recurs stable composite]
              (run toggle "(defenvironment ticking (assume (not (eventually state.done))))
               (defproperty recurring (always (eventually state.on)))
               (defproperty stable (eventually (always state.on)))
               (defproperty logic (implies (and (not state.done) (eventually state.on))
                                           (or state.done (always (eventually (not state.on))))))
               (verify toggle (under ticking) (check recurring stable logic))")]
          (assert.is_nil recurs.hit)
          (assert.is_false stable.hit.terminal)
          (assert.is_nil composite.hit))))
    (it "checks safety from the real roots and distinguishes partial feasibility"
      (fn []
        (let [[unsafe restricted]
              (run (read "examples/progress/counter.fnl")
                   "(defenvironment limited
                      (parameters {:limit [1 2 3]})
                      (domain {:count (range 0 3) :limit (range 1 3)})
                      (assume (< state.limit 3)))
                    (defproperty unsafe (always (= state.count 0)))
                    (defproperty restricted (always (< state.limit 3)))
                    (verify counter (under limited) (check unsafe restricted))")]
          (assert.truthy unsafe.hit)
          (assert.is_nil restricted.hit)
          (assert.same [3] restricted.missing))))
    (it "rejects schema errors before running checks"
      (fn []
        (each [_ bad (ipairs ["(defenvironment e (schedule (drain) (round-robin :tick)))"
                              "(defenvironment e (after-churn :tick) (weak-fair :tick))"
                              "(defenvironment e (strong-fair :tick) (weak-fair :tick))"
                              "(defenvironment e (weak-fair :bad))"
                              "(defenvironment e (domain {:on [false]}))"
                              "(defenvironment e) (defenvironment e)"
                              "(defenvironment e) (defproperty bad (eventually 123))"
                              "(defenvironment e) (defproperty bad (os.exit 1))"
                              "(defenvironment e) (defproperty bad (always state.absent))"
                              "(defenvironment e) (defproperty bad (not true false))"])]
          (let [(ok msg) (pcall run toggle (.. bad "\n(defproperty p true) (verify toggle (under e) (check p))"))]
            (assert.is_false ok)
            (assert.truthy (msg:find "test.spec.fnl:1" 1 true) msg)))))
    (it "rejects duplicate bounds, empty roots and escaping transitions"
      (fn []
        (each [_ [limits bounds message]
               (ipairs [["[1]" ":count (range 0 1) :count (range 0 2)" "duplicate bound count"]
                        ["[0]" ":count (range 0 1)" "no successful initializations"]
                        ["[2]" ":count (range 0 1)" "domain escape"]])]
          (let [spec (.. "(defenvironment e (parameters {:limit " limits "}) (domain {"
                         bounds " :limit (range 1 2)})) (defproperty p true) (verify counter (under e) (check p))")
                (ok msg) (pcall run (read "examples/progress/counter.fnl") spec)]
            (assert.is_false ok)
            (assert.truthy (msg:find message 1 true) msg)))))))

(local wire (require :lemma-machines.wire))
(local interp (require :verification.reference.interpreter))
(local runner (require :verification.fixtures.runner))
(local diff (require :verification.replay.differential))

(fn round-trip [kind data]
  (let [text (wire.write kind data)
        restored (wire.read kind text)]
    (assert.are.same data restored)
    (assert.are.equal text (wire.write kind restored))
    restored))

(fn replay [c]
  (let [src (runner.source-of c runner.read-file)
        m (round-trip :ir (assert (interp.parse src.text src.filename)))
        h (interp.load m)
        compiled runner.backends.compiled
        handle (. (compiled.prepare src) :machine)
        fields (accumulate [fs nil _ i (ipairs m.inputs)]
                 (if (= i.kind c.input.type) i.fields fs))
        event {:pre (wire.slots m.state c.pre) :input c.input.type
               :args (wire.slots fields c.input) :enabled c.enabled
               :action (. c.enabled 1)
               :post (when c.post (wire.slots m.state c.post))
               :failure (diff.failure c.raises)}
        trace (round-trip :trace {:machine m.name :events [event]})
        e (. trace.events 1)
        pre (wire.unpack-slots m.state e.pre)
        input (wire.unpack-slots fields e.args)]
    (set input.type e.input)
    (let [r (interp.backend.transition h pre input)
          s (compiled.transition handle c.pre c.input)]
      (assert.is_nil (diff.compare-transition r s))
      (assert.are.same e.enabled r.enabled)
      (assert.are.equal e.action r.action)
      (assert.are.equal e.failure (diff.failure r.raised))
      (assert.are.same c.post r.successor)
      (when e.post (assert.are.same e.post (wire.slots m.state r.successor))))))

(describe "portable v1"
  (fn []
    (it "preserves byte strings, false, integer limits and canonical order"
      (fn []
        (round-trip :trace [false math.mininteger math.maxinteger
                            "é\n\0%00\"\\"])
        (assert.are.equal "(lemma-trace 1 (record (\"a\" false) (\"z\" (seq))))"
                          (wire.write :trace {:z [] :a false}))))
    (it "rejects extensions, floats, sparse tables and noncanonical data"
      (fn []
        (each [_ text (ipairs ["(lemma-ir 2 (seq))" "(lemma-ir 1 (extra))"
                               "(lemma-ir 1  1)" "(lemma-ir 1 1) true"])]
          (assert.has_error #(wire.read :ir text)))
        (assert.has_error #(wire.write :trace [1.5]))
        (assert.has_error #(wire.write :trace {2 true}))))
    (it "replays counter, steering and optional false against handwritten outcomes"
      (fn []
        (each [_ file (ipairs [:guards :steering :options])]
          (each [_ c (ipairs (runner.load (.. "verification/fixtures/cases/" file ".fnl")))]
            (when c.quint-domain? (replay c))))))
    (it "preserves initialization and requirement failures"
      (fn []
        (each [_ c (ipairs (runner.load :verification/fixtures/cases/initialization.fnl))]
          (when (= c.machine :examples/counter/machine.fnl)
            (let [m (round-trip :ir (assert (interp.parse (runner.read-file c.machine) c.machine)))
                  e (. (round-trip :trace {:machine m.name
                                           :events [{:init c.init
                                                     :failure (diff.failure c.raises)
                                                     :post (when c.post (wire.slots m.state c.post))}]})
                       :events 1)
                  r (interp.backend.initial (interp.load m) e.init)]
              (assert.are.same c.post r.state)
              (assert.are.equal e.failure (diff.failure r.raised)))))))))

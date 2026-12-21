;; The requests extend the turn policy without changing it, and a lost request
;; is visible only in the outputs.
(local fennel (require :fennel))
(local ir (require :lemma-machines.ir))
(local wire (require :lemma-machines.wire))
(local expand (require :lemma-machines.expand))
(local interp (require :verification.reference.interpreter))
(local runner (require :verification.fixtures.runner))
(local differential (require :verification.replay.differential))
(local mutants (require :verification.lib.mutants))
(local space (require :examples.turn.space))

(local PATH :examples/turn-requests/machine.fnl)
(local text (runner.read-file PATH))
(local initials (space.initials [1 2 3 7] [:nil :none :auto :required]))

(fn parse [text] (assert (interp.parse text PATH)))
(fn explore [text subject]
  (differential.explore subject {: text :filename PATH} initials (space.inputs)))

;; What the next phase obliges the host to do, stated from the phases alone.
(local OBLIGATION {:poll [:poll-input] :refuse [:refuse-tools] :execute [:run-tools]
                   :request [:request-reply] :done [:finish] :failed [:notify :finish]})

(fn violations [text]
  (let [h (interp.load (parse text))
        m (fennel.eval text {:filename PATH})
        queue [] seen {} bad {}]
    (var steps 0)
    (fn visit [s]
      (let [k (runner.view s)]
        (when (not (. seen k)) (tset seen k true) (table.insert queue s))))
    (each [_ args (ipairs initials)] (visit (m.initial (table.unpack args 1 args.n))))
    (each [_ s (ipairs queue)]
      (each [_ i (ipairs (space.inputs))]
        (when (< 0 (length (interp.enabled h s i)))
          (let [(post outputs) (m.step s i)
                kinds (icollect [_ o (ipairs outputs)] o.type)]
            (set steps (+ steps 1))
            (when (runner.first-difference "" (. OBLIGATION post.phase) kinds)
              (tset bad post.phase true))
            (visit post)))))
    (values bad steps)))

(describe "turn requests"
  (fn []
    (it "erase to exactly the turn policy"
      (fn []
        (let [turn (assert (interp.parse (runner.read-file :examples/turn/machine.fnl) "t"))
              erased (ir.erase-outputs (parse text))]
          (set erased.name turn.name)
          (assert.are.same (ir.strip-locations turn) (ir.strip-locations erased)))))
    (it "agree on every bounded transition"
      (fn []
        (let [r (explore text runner.backends.compiled)]
          (assert.is_nil r.mismatch (?. r :mismatch :report))
          (assert.are.equal 5547 r.transitions))))
    (it "tell the host what each phase needs, once and in order"
      (fn []
        (let [(bad steps) (violations text)]
          (assert.are.same {} bad)
          (assert.is_true (> steps 500)))))
    (it "expose a lost request that leaves every state correct"
      (fn []
        (let [[row] (mutants.rows :examples/turn-requests)
              mutant (mutants.replace-once text row.from row.to)
              failed (. (runner.run runner.backends.compiled nil
                                    {:read #(if (= $1 PATH) mutant (runner.read-file $1))})
                        :failed)]
          (assert.are.same (ir.strip-locations (ir.erase-outputs (parse text)))
                           (ir.strip-locations (ir.erase-outputs (parse mutant))))
          (assert.are.same {:execute true} (pick-values 1 (violations mutant)))
          (assert.are.same [:outputs/execute-runs-tools]
                           (icollect [_ f (ipairs failed)] f.id))
          (assert.are.equal "outputs[1]" (. failed 1 :path)))))
    (it "are compared by the differential"
      (fn []
        ;; Rename an emitted kind in generated code only.
        (var edited false)
        (fn rename [x]
          (when (= :table (type x))
            (each [k v (pairs x)]
              (if (= v :run-tools) (do (set edited true) (tset x k :run-tool))
                  (rename v))))
          x)
        (let [r (explore text (differential.emitted-backend :renamed nil rename))]
          (assert.is_true edited)
          (assert.are.equal "outputs[1].type" (. r.mismatch :path)))))
    (it "round-trip through expanded source and version 2"
      (fn []
        (let [m (parse text)]
          (assert.are.same (ir.strip-locations m)
                           (ir.strip-locations (parse (expand.machine m))))
          (let [text (wire.write :ir m)]
            (assert.are.equal "(lemma-ir 2 " (string.sub text 1 12))
            (assert.are.same m (wire.read :ir text))
            ;; Each document has one valid version.
            (assert.has_error #(wire.read :ir (.. "(lemma-ir 1 " (string.sub text 13)))
                              "noncanonical encoding")
            (assert.has_error #(wire.read :ir (.. "(lemma-ir 3 " (string.sub text 13)))
                              "noncanonical encoding")
            (assert.has_error #(wire.read :ir (.. "(lemma-ir 4 " (string.sub text 13)))
                              "unsupported version 4")))))))

(describe "version 2 replay"
  (fn []
    ;; The handwritten cases as trace events, run by the checked Lua adapter and
    ;; the interpreter from an exported document alone.
    (local conformance (require :verification.replay.conformance))
    (local m (wire.read :ir (wire.write :ir (parse text))))
    (local events
      (icollect [_ c (ipairs (runner.load :verification/fixtures/cases/outputs.fnl))]
        (let [variant (accumulate [found nil _ v (ipairs m.inputs)]
                        (if (= v.kind c.input.type) v found))
              e {:pre (wire.slots m.state c.pre) :input c.input.type
                 :args (wire.slots variant.fields c.input) :enabled c.enabled}]
          (if c.post
              (do (set e.action (. c.enabled 1))
                  (set e.post (wire.slots m.state c.post))
                  (set e.outputs (wire.output-slots m c.outputs)))
              (set e.failure :disabled))
          e)))
    (it "reproduces the expected outputs, and notices a reordered pair"
      (fn []
        (let [trace {:machine m.name : events}
              text (wire.write :trace trace)]
          (assert.are.equal "(lemma-trace 2 " (string.sub text 1 15))
          (assert.are.equal text (conformance.replay m (wire.read :trace text)))
          (var swapped false)
          (each [_ e (ipairs events)]
            (when (and e.outputs (= 2 (length e.outputs)))
              (set swapped true)
              (set e.outputs [(. e.outputs 2) (. e.outputs 1)])))
          (assert.is_true swapped)
          (assert.are_not.equal (wire.write :trace trace) (conformance.replay m trace)))))))

(describe "output declarations"
  (fn []
    (fn rejects [body pattern]
      (let [(m err) (interp.parse (.. "(defmachine m (state {:n int}) (input :go {})
 (output :a {:x int :y (option str)}) (init [] {:n 0})\n" body ")") "m.fnl")]
        (assert.is_nil m)
        (assert.truthy (string.find err pattern 1 true) err)))
    (it "are checked at elaboration"
      (fn []
        (rejects "(action s :go true {} (emit :b))" "emit uses undeclared output b")
        (rejects "(action s :go true {} (emit :a))" "emit a must set field x")
        (rejects "(action s :go true {} (emit :a {:x true}))" "field x expects int, got bool")
        (rejects "(action s :go true {} (emit :a {:x 1 :z 1}))" "emit a sets undeclared field z")
        (rejects "(action s :go true {} (emit :a {:x 1} {}))" "emit takes an output kind and a record")
        (rejects "(action s :go true (emit :a {:x 1}) {})" "action takes a name")
        (rejects "(output :a {}) (action s :go true {})" "duplicate output a")
        (rejects "(output :b {:x str}) (action s :go true {})"
                 "output field x has different types in different outputs")
        (rejects "(output :b {:type str}) (action s :go true {})" "reserved for the input tag")))))

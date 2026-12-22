;; Checking blocks: the shipped machine never sees one, the checkers do.
(local fennel (require :fennel))
(local ir (require :lemma-machines.ir))
(local wire (require :lemma-machines.wire))
(local checked (require :verification.reference.checked))
(local diff (require :verification.replay.differential))
(local domain (require :verification.domains.domain))
(local explorer (require :verification.exploration.explorer))
(local expand (require :lemma-machines.expand))
(local interp (require :verification.reference.interpreter))
(local mutants (require :verification.lib.mutants))
(local refinement (require :verification.correspondence.refinement))
(local runner (require :verification.fixtures.runner))

(local TICKETS "verification/fixtures/check-only/")
(local SYSTEM "verification/fixtures/batch-system/")
(local BATCH "examples/batch/")
(fn source [path ?from ?to]
  (let [text (runner.read-file path)]
    {:filename path :text (if ?from (mutants.replace-once text ?from ?to) text)}))
(fn without-block [text]
  "The module as a reader would write it with no block, which comes last."
  (.. (text:sub 1 (- (assert (text:find "%(checking")) 1)) ")\n"))
(fn compiled [text] (fennel.compileString text {:filename "m.fnl"}))

(describe "the shipped machine"
  (fn []
    (it "compiles and exports exactly as if the block were absent"
      (fn []
        (each [_ path (ipairs [(.. TICKETS "machine.fnl") (.. BATCH "policy.fnl")])]
          (let [text (runner.read-file path)
                bare (without-block text)]
            (assert.are.equal (compiled bare) (compiled text))
            (assert.are.equal (wire.write :ir (interp.parse bare "m.fnl"))
                              (wire.write :ir (interp.parse text "m.fnl")))))))
    (it "cannot use what the block declares"
      (fn []
        (each [_ [shipped block message] (ipairs
            [["(action go :go state.seen {:n 1})" "" "m.fnl:2: state field seen exists only while checking"]
             ["(action go :go true {:seen true})" "" "m.fnl:2: update sets seen, which exists only while checking"]
             ["(action go :go true {:n (+ state.n extra)})" "(const extra 1)" "m.fnl:2: unknown name extra"]
             ["(action go :go (odd? state.n) {})" "(defn odd? [n int] (= n 1))" "m.fnl:2: operation odd? is not allowed in a machine expression"]
             ["(action go :go true {}) (action stop :stop true {})" "(input :stop)" "m.fnl:2: action stop uses undeclared input stop"]
             ["(action go :go true {})" "(track :go {:n 1})" "m.fnl:3: track sets undeclared field n"]
             ["(action go :go true {})" "(action again :go true {:seen true})"
              "m.fnl:3: action again may not handle go, an input of the machine; use assume or track"]
             ["(action go :go true {})" "(input :end) (action end :end true {:n 1})" "m.fnl:3: update sets undeclared field n"]
             ["(action go :go true {})" "(input :end) (assume :end true) (action end :end true {})"
              "m.fnl:3: assume needs an input of the machine, not end"]
             ["(action go :go true {})" "(track :go {}) (track :go {})" "m.fnl:3: duplicate track go"]
             ["(action go :go true {})" "(output :log)" "m.fnl:3: a checking block declares no outputs"]
             ["(action go :go true {})" "(assume :go state.n)" "m.fnl:3: assume expects bool, got int"]])]
          (let [(m why) (interp.parse
                          (.. "(defmachine m (state {:n int}) (input :go) (init [] {:n 0})\n" shipped
                              "\n(checking (state {:seen bool}) (init {:seen false}) " block "))") "m.fnl")]
            (assert.is_nil m shipped)
            (assert.are.equal message why)))))
    (it "keeps its names, its init and its one block to itself"
      (fn []
        (each [_ [block message] (ipairs
            [["(checking (state {:n bool}) (init {:n false}))" "declared both by the machine and while checking"]
             ["(checking (state {:seen bool}))" "init must set field seen"]
             ["(checking (state {:seen bool}) (init {:seen false :n 1}))" "init sets undeclared field n"]
             ["(checking (invariant a true)) (checking (invariant b true))" "duplicate checking block"]
             ["(assume :go true)" "unknown machine statement assume"]])]
          (let [(m why) (interp.parse (.. "(defmachine m (state {:n int}) (input :go) (init [] {:n 0})
            (action go :go true {}) " block ")") "m.fnl")]
            (assert.is_nil m block)
            (assert.truthy (why:find message 1 true) why)))))))

(describe "the checked machine"
  (fn []
    (it "is the machine a reader would write out by hand"
      (fn []
        (let [src (source (.. TICKETS "machine.fnl"))
              m (assert (checked.parse src.text src.filename))
              by-hand "(defmachine tickets
                (state {:open int :cap int :held (array 2 bool) :closed bool})
                (input :take {:id int}) (input :finish {:id int}) (input :close)
                (init [cap int] (requires (> cap 0)) (requires (<= cap 2)) {:open 0 : cap :held false :closed false})
                (action take :take (and (not state.closed) (not (at state.held input.id true)) (< state.open state.cap))
                  {:open (+ state.open 1) :held (put state.held input.id true)})
                (action finish :finish (and (at state.held input.id false) (> state.open 0))
                  {:open (- state.open 1) :held (put state.held input.id false)})
                (action close :close (and (= state.open 0) (not state.closed)) {:closed true})
                (invariant counts-held (= state.open (count (for [i 1 2] (at state.held i)))))
                (invariant within-cap (and (> state.cap 0) (<= state.open state.cap) (<= state.cap 2)))
                (invariant closed-empty (or (not state.closed) (= state.open 0))))"]
          (assert.are.same (ir.strip-locations (assert (interp.parse by-hand "h.fnl"))) (ir.strip-locations m))
          (assert.are.same (ir.strip-locations m)
                           (ir.strip-locations (assert (interp.parse (expand.machine m) "e.fnl")))))))
    (it "matches a system that repeats the policy by hand, state by state and step by step"
      (fn []
        (fn steps [g]
          "Every edge as text, with the child the handwritten system picks itself."
          (let [out {}]
            (var n 0)
            (each [_ node (ipairs g.nodes)]
              (tset out (runner.view node.path.state) true)
              (each [_ e (ipairs node.edges)]
                (let [input (. g.env.domain.inputs e.choice)]
                  (set n (+ n 1))
                  (tset out (runner.view [node.path.state e.tag (or input.outcome input.unwind false)
                                          (. g.nodes e.to :path :state)]) true))))
            (values out n)))
        (let [ours (refinement.relation (source (.. BATCH "policy.fnl")) (fennel.dofile (.. BATCH "domain.fnl")))
              theirs (refinement.relation (source (.. SYSTEM "system.fnl")) (fennel.dofile (.. SYSTEM "domain.fnl")))
              (a edges) (steps ours)
              (b expected) (steps theirs)]
          (assert.are.equal 5014 (length ours.nodes))
          (assert.are.equal 7412 edges)
          (assert.are.equal expected edges)
          (assert.is_nil (runner.first-difference :graph b a)))))
    (it "still compares the compiled code, which has no block"
      (fn []
        (let [src (source (.. TICKETS "machine.fnl"))
              m (assert (checked.parse src.text src.filename))
              d (domain.build m (fennel.dofile (.. TICKETS "domain.fnl")))]
          (assert.is_true (. (explorer.validate src m d) :complete?))
          ;; Only the emitted code changes here. The IR and the block do not.
          (let [r (explorer.validate src m d (diff.emitted-backend :late-cap {:< :<=}))]
            (assert.are.equal :translation r.failure)))))
    (it "counts the calls that assumptions leave out"
      (fn []
        (fn count [?from ?to]
          (let [src (source (.. TICKETS "machine.fnl") ?from ?to)
                m (assert (checked.parse src.text src.filename))
                d (domain.build m (fennel.dofile (.. TICKETS "domain.fnl")))
                (observe counts) (checked.coverage m d.inputs)]
            (assert.is_true (. (explorer.validate src m d nil observe) :complete?))
            counts))
        (assert.are.same {:take {:offered 6 :excluded 18} :finish {:offered 6 :excluded 14}
                          :close {:offered 2 :excluded 0}} (count))
        (assert.are.equal 0 (. (count "(at state.held input.id false))\n" "false)\n") :finish :offered))))))

(describe "a handwritten system"
  (fn []
    (local spec (fennel.dofile (.. SYSTEM "refine.fnl")))
    (local bounds (fennel.dofile (.. SYSTEM "domain.fnl")))
    (it "takes only steps the shipped policy takes"
      (fn []
        (let [r (refinement.embed (refinement.relation (source (.. SYSTEM "system.fnl")) bounds)
                                  (source (.. BATCH "policy.fnl")) spec)]
          (assert.is_nil r.failure)
          (assert.are.equal 6476 r.visible)
          (assert.are.equal 936 r.hidden))))
    (it "is refuted when the shipped policy departs from it"
      (fn []
        (set bounds.params {:n [1 2] :cap [1 2]})
        (let [graph (refinement.relation (source (.. SYSTEM "system.fnl")) bounds)]
          (each [_ [from to] (ipairs
              [["(< active state.cap)" "(<= active state.cap)"]
               ["(max last task)" "task"]
               ["(= state.completed state.n) :commit" "false :commit"]
               ["{:phase :cancel :unwind input.unwind}" "{:phase :cancel}"]
               [": cap :next 1" ": cap :next 2"]
               ["(action yielded :yielded (= state.phase :yield)" "(action yielded :yielded false"]])]
            (let [r (refinement.embed graph (source (.. BATCH "policy.fnl") from to) spec)]
              (assert.is_string r.failure from)
              (assert.is_string r.trace from))))))))

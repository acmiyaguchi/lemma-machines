;; Independent counts, shortest paths and error controls for finite search.
(local fennel (require :fennel))
(local domain (require :verification.domains.domain))
(local interp (require :verification.reference.interpreter))
(local runner (require :verification.fixtures.runner))
(local explorer (require :verification.exploration.explorer))
(local wire (require :lemma-machines.wire))

(fn load-case [name ?mutant]
  (let [dir (if (= name :tutorial) "examples/counter" (= name :turn) "examples/turn" (.. "verification/fixtures/" name))
        filename (.. dir "/machine.fnl")
        read (if ?mutant
                 (let [row (runner.mutant-row (.. dir "/mutants.tsv") ?mutant)]
                   (runner.edited-read filename row.from row.to))
                 runner.read-file)
        text (read filename)
        m (assert (interp.parse text filename))]
    (values m (domain.build m (fennel.dofile (.. dir "/domain.fnl"))) {: filename : text})))

(describe "finite exploration"
  (fn []
    (it "counts counter states, disabled inputs and accepted edges"
      (fn []
        ;; For limit L, L counting states, 2L manual stops and one clamp.
        ;; Each counting state accepts 4 adds and 2 stops. Stops accept reset.
        (let [(m d) (load-case :tutorial)]
          (assert.are.same {:initials 3 :states 21 :edges 51 :disabled 117
                            :terminals 0 :complete? true} (explorer.search m d))
          (assert.are.equal :limit (. (explorer.search m d 3) :failure)))))
    (it "rejects a vacuous search and distinguishes induction roots"
      (fn []
        (let [(m d src) (load-case :tutorial)
              invalid (domain.build m {:params {:limit [0]}
                                       :state {:count [0 3] :limit [1 3] :note ["manual"]}
                                       :input {:by [0 4] :why ["manual"]}})
              path [{:choice 0 :state {:count 2 :limit 3 :mode :counting}}
                    {:choice 2 :state {:count 3 :limit 3 :mode :stopped :note "limit"}}]
              trace (wire.read :trace (explorer.replay src m d path))]
          (assert.is_false (. (explorer.search m invalid) :complete?))
          (assert.are.equal 1 (length trace.events))
          (assert.are.equal :add-to-limit (. trace.events 1 :action)))))
    (it "separates terminals, domain escapes and incomplete searches"
      (fn []
        (let [(m d) (load-case :nullary-single)
              r (explorer.search m d)
              small (domain.build m {:state {:n [0 1]}})
              escape (explorer.search m small)]
          (assert.are.equal 1 r.terminals)
          (assert.are.equal 1 r.disabled)
          (assert.are.equal :escape escape.failure)
          (assert.is_false escape.complete?)
          (assert.are.equal 3 (length escape.path)))))
    (it "replays a shortest overlap and two invariant failures, rejecting a bad snapshot"
      (fn []
        (each [_ [mutant kind steps] (ipairs [[:deterministic :overlap 1]
                                             [:inv_count_in_range :invariant 1]
                                             [:inv_note_only_when_stopped :invariant 2]])]
          (let [(m d src) (load-case :tutorial mutant)
                r (explorer.search m d)
                trace (wire.read :trace (explorer.replay src m d r.path))]
            (assert.are.equal kind r.failure)
            (assert.are.equal (+ 1 steps) (length trace.events))
            (tset r.path 1 :state :count 999)
            (assert.has_error #(explorer.replay src m d r.path))))))))

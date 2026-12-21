;; The mailbox laws in every reachable state of a small domain, planted faults,
;; and one long run that no check bounds.
(local fennel (require :fennel))
(local domain (require :verification.domains.domain))
(local explorer (require :verification.exploration.explorer))
(local graph (require :verification.spec.graph))
(local interp (require :verification.reference.interpreter))
(local mutants (require :verification.lib.mutants))
(local parse (require :verification.spec.parse))
(local runner (require :verification.fixtures.runner))
(local safety (require :verification.spec.safety))
(local DIR "examples/mailbox/")
(local TEXT (runner.read-file (.. DIR "policy.fnl")))
(fn source [?from ?to]
  {:filename (.. DIR "policy.fnl") :text (if ?from (mutants.replace-once TEXT ?from ?to) TEXT)})
(fn small [size seqs]
  (let [d (fennel.dofile (.. DIR "domain.fnl"))]
    (set d.state.steering {:length [0 size] :item [1 seqs]})
    (set d.state.follow-up {:length [0 size] :item [1 seqs]})
    (set d.state.first-up [1 seqs])
    (set d.state.next-seq [1 (+ seqs 1)])
    d))
(fn search [src bounds]
  (let [m (assert (interp.parse src.text src.filename))]
    (explorer.search m (domain.build m bounds))))

(describe "session mailbox"
  (fn []
    (it "keeps its laws wherever a run stays in the domain or leaves it"
      (fn []
        (let [r (search (source) (small 2 2))]
          (assert.is_true r.complete? r.name)
          (assert.is_true (< 0 r.outside)))))
    (it "breaks a law under each planted fault"
      (fn []
        (each [_ [from to law] (ipairs
            [["(action release {:kind :none :job nil :cancel? false :steering []}"
              "(action release {:kind :none :job nil :cancel? false}" :steering-needs-a-turn]
             ["(= j.key input.key)" "(= j.id 0)" :job-keys-are-unique]
             [":follow-up (remove state.follow-up index) :start? false" ":follow-up (remove state.follow-up index)"
              :a-pending-start-has-its-line]
             [":next-seq (+ seq 1)" ":next-seq (if steer? seq (+ seq 1))" :lines-wait-once]])]
          (assert.are.equal law (. (search (source from to) (small 1 2)) :name) from))))
    (it "breaks a step rule when follow-ups overtake steering"
      (fn []
        (let [src (source "(= input.queue :steering) (= (length state.steering) 0))" "(= input.queue :steering) true)")
              m (assert (interp.parse src.text src.filename))
              [job] (parse.parse m (runner.read-file (.. DIR "verify.fnl")) "verify.fnl")
              rule (accumulate [found nil _ p (ipairs job.properties)]
                     (if (= p.name :steering-goes-first) p found))]
          (assert.is_truthy (safety.violation
                              (graph.build src m {:name :small :domain (domain.build m (small 1 3)) :exclude {}})
                              rule)))))
    (it "rejects rules about later behavior when runs are cut short"
      (fn []
        (let [m (assert (interp.parse TEXT "policy.fnl"))
              text (mutants.replace-once (runner.read-file (.. DIR "verify.fnl"))
                     "(defproperty every-offer-is-answered\n  (on :offer true (= 1 (+ (emitted :admitted) (emitted :refused)))))"
                     "(defproperty every-offer-is-answered (eventually (= state.kind :none)))")
              (ok why) (pcall parse.parse m text "verify.fnl")]
          (assert.is_false ok)
          (assert.is_truthy (string.find why "cannot use stop-outside" 1 true) why))))
    (it "has no limit of its own"
      (fn []
        (let [api (fennel.dofile (.. DIR "policy.fnl"))
              offer {:type :offer :start-now? false :follow-up? true}]
          (var s (api.initial))
          (for [_ 1 1000] (set s (api.step s offer)))
          (assert.are.equal 1000 (length s.follow-up))
          (assert.are.equal 1000 (. s.follow-up 1000)))))))

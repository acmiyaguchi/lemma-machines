;; Independent reference replay and finite relation observations.
(local f (require :fennel))
(local wire (require :lemma-machines.wire))
(local backend (require :hosts.fennel.lua))
(local runner (require :verification.fixtures.runner))
(local interp (require :verification.reference.interpreter))
(local diff (require :verification.replay.differential))

(fn reference [m]
  (let [h (interp.load m true)]
    (backend.strict m {:initial (fn [...] (interp.initial h [...] ))
                   :enabled (fn [s i] (interp.enabled h s i))
                   :step (fn [s i] (interp.step h s i))
                   :step-with-action (fn [s i] (interp.step h s i))})))

(fn slots [fields xs]
  (let [(ok rec) (pcall wire.unpack-slots fields xs)]
    (when (not ok) (error "malformed" 0))
    rec))

(fn observe [m api e]
  (let [out (if e.init {:init e.init} {:pre e.pre :input e.input :args e.args})]
    (fn execute []
      (if e.init
          (let [params (slots m.params e.init)
                args (collect [i p (ipairs m.params)] i (. params p.name))]
            (api.initial (table.unpack args 1 (length m.params))))
          (let [s (slots m.state e.pre)
                variant (accumulate [v nil _ row (ipairs m.inputs)]
                          (if (= row.kind e.input) row v))
                _ (when (not variant) (error "malformed" 0))
                input (slots variant.fields e.args)]
            (set input.type e.input)
            (let [before (runner.view [s input])
                  (ok names) (pcall api.enabled s input)
                  (success result action outputs) (pcall api.step-with-action s input)]
              (assert (= before (runner.view [s input])) "mutated caller")
              (when ok (set out.enabled names))
              (when (not success) (error result 0))
              (assert (not (or (rawequal result s) (rawequal result input))))
              (set out.action action)
              (when m.outputs (set out.outputs (wire.output-slots m outputs)))
              result))))
    (let [(ok result) (pcall execute)]
      (if ok (set out.post (wire.slots m.state result))
          (= result "malformed") (set out.failure :malformed)
          (or (= result "integer overflow") (not= :evaluation (diff.failure result)))
          (set out.failure (diff.failure result))
          (error result 0)))
    out))

(fn replay [m trace]
  (assert (= m.name trace.machine))
  (let [compiled (backend.compile m)
        ref (reference m)
        events (icollect [i e (ipairs trace.events)]
                 (let [a (observe m compiled e)
                       b (observe m ref e)]
                   (assert (not (runner.first-difference :result a b))
                           (.. "interpreter mismatch at " m.name " event " i " "
                               (runner.view a) " vs " (runner.view b)))
                   a))]
    (wire.write :trace {:machine m.name : events})))

;; Collect every root and query separately from the handwritten cases.
;; The interpreter uses the supplied export. The compiled side uses the
;; original Fennel module, so disagreements fail before replay elsewhere.
(fn relation [m filename domain-file]
  (let [explorer (require :verification.exploration.explorer)
        domain (require :verification.domains.domain)
        src {: filename :text (runner.read-file filename)}
        d (domain.build m (f.dofile domain-file))
        variants (collect [_ i (ipairs m.inputs)] i.kind i.fields)
        events []]
    (fn observe-query [pre k r]
      (let [input (. d.inputs k)
            post (or r.state r.successor)
            e (if pre
                  {:pre (wire.slots m.state pre) :input input.type
                   :args (wire.slots (. variants input.type) input)
                   :enabled r.enabled :action r.action}
                  {:init (wire.slots m.params
                           (collect [i p (ipairs m.params)] p.name (. d.params k i)))})]
        (when r.outputs (set e.outputs (wire.output-slots m r.outputs)))
        (if post (set e.post (wire.slots m.state post))
            (set e.failure (diff.failure r.raised)))
        (table.insert events e)))
    (let [result (explorer.validate src m d nil observe-query)]
      (assert result.complete? (runner.view result))
      (wire.write :trace {:machine m.name : events}))))


{: slots : replay : relation}

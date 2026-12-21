;; Trusted v1 files in, canonical observations out. Replay takes data alone.
;; Relation checks additionally use the matching Fennel module and domain.
(local f (require :fennel))
(set f.path (.. "./src/?.fnl;./?.fnl;" f.path))
(set f.macro-path (.. "./src/?.fnl;" f.macro-path))
(local wire (require :lemma-machines.wire))
(local backend (require :hosts.fennel.lua))
(local runner (require :spec.machines.fixtures.runner))
(local interp (require :spec.machines.interpreter))
(local diff (require :spec.machines.differential))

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
                  (success result action) (pcall api.step-with-action s input)]
              (assert (= before (runner.view [s input])) "mutated caller")
              (when ok (set out.enabled names))
              (when (not success) (error result 0))
              (assert (not (or (rawequal result s) (rawequal result input))))
              (set out.action action)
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
    (io.write (wire.write :trace {:machine m.name : events}))))

;; Collect every root and query separately from the handwritten cases.
;; The interpreter uses the supplied export. The compiled side uses the
;; original Fennel module, so disagreements fail before replay elsewhere.
(fn directory [m]
  (case m.name
    :capped-counter "spec/machines/tutorial/"
    :turn-policy "spec/machines/turn/"
    _ (error (.. "no finite domain for " m.name))))

(fn relation [m]
  (let [explorer (require :spec.machines.explorer)
        domain (require :lemma-machines.domain)
        filename (.. (directory m) "machine.fnl")
        src {: filename :text (runner.read-file filename)}
        d (domain.build m (f.dofile (.. (directory m) "domain.fnl")))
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
        (if post (set e.post (wire.slots m.state post))
            (set e.failure (diff.failure r.raised)))
        (table.insert events e)))
    (let [result (explorer.validate src m d nil observe-query)]
      (assert result.complete? (runner.view result))
      (io.write (wire.write :trace {:machine m.name : events})))))

;; Reuse the independent rule on actual observations, including rejections.
(fn steering [m trace]
  (assert (= :turn-policy m.name trace.machine))
  (let [contract (require :spec.machines.turn.contract)
        variants (collect [_ i (ipairs m.inputs)] i.kind i.fields)
        transitions (icollect [_ e (ipairs trace.events)]
                      (when e.pre
                        (let [input (slots (. variants e.input) e.args)]
                          (set input.type e.input)
                          {:pre (slots m.state e.pre) : input
                           :post (when e.post (slots m.state e.post))})))
        result (contract.check transitions)]
    (print result.applicable (length result.witnesses) (length result.violations))
    (each [_ violation (ipairs result.violations)]
      (print violation.why))))

(fn boards [m n]
  (let [lib (require :examples.lib)
        bounds {:state {:row [0 n]}}
        solutions []]
    (for [r 1 n] (tset bounds.state (.. "q" r) [0 n]))
    (let [d ((. (require :lemma-machines.domain) :build) m bounds)
          count (lib.search {: m : d :api (backend.compile m)}
                  (fn [s]
                    (when (= s.row n)
                      (table.insert solutions
                        (table.concat (fcollect [r 1 n] (. s (.. "q" r))))))
                    false))]
      (table.sort solutions)
      (print count (table.concat solutions " ")))))

(let [[cmd path opt] arg]
  (if (= cmd :queens)
      (io.write (wire.write :ir (. ((. (require :examples.queens) :build)
                                     (tonumber path) (= opt :bad)) :m)))
      (let [m (wire.read :ir (runner.read-file path))]
        (case cmd
          :boards (boards m (tonumber opt))
          :replay (replay m (wire.read :trace (runner.read-file opt)))
          :relation (relation m)
          :counter-relation (relation m)
          :steering (steering m (wire.read :trace (runner.read-file opt)))
          :models (let [q (require :lemma-machines.quint)
                        tla (require :lemma-machines.tla)
                        d (f.dofile (.. (directory m) "domain.fnl"))
                        (model cfg) (tla.model m d)]
                    (each [name data (pairs {:model.qnt (q.model m d)
                                            :checks.tsv (q.checks m)
                                            :verify.tsv (q.verify m d.steps)
                                            :Machine.tla model :Machine.cfg cfg
                                            :Induction.cfg (cfg:gsub "INIT Init" "INIT Induction")})]
                      (with-open [file (assert (io.open (.. opt "/" name) :w))]
                        (file:write data))))
          _ (error "unknown bridge command")))))

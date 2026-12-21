;; Trusted v1 files in, canonical observations out. Replay takes data alone.
;; Relation checks additionally use the matching Fennel module and domain.
(local f (require :fennel))
(set f.path (.. "./hosts/fennel/src/?.fnl;./?.fnl;" f.path))
(set f.macro-path (.. "./hosts/fennel/src/?.fnl;" f.macro-path))
(local wire (require :lemma-machines.wire))
(local backend (require :hosts.fennel.lua))
(local runner (require :verification.fixtures.runner))
(local replay (require :verification.replay.conformance))
(local slots replay.slots)

;; Reuse the independent rule on actual observations, including rejections.
(fn steering [m trace]
  (assert (= :turn-policy m.name trace.machine))
  (let [contract (require :examples.turn.contract)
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
  (let [lib (require :verification.exploration.search)
        bounds {:state {:row [0 n]}}
        solutions []]
    (for [r 1 n] (tset bounds.state (.. "q" r) [0 n]))
    (let [d ((. (require :verification.domains.domain) :build) m bounds)
          count (lib.search {: m : d :api (backend.compile m)}
                  (fn [s]
                    (when (= s.row n)
                      (table.insert solutions
                        (table.concat (fcollect [r 1 n] (. s (.. "q" r))))))
                    false))]
      (table.sort solutions)
      (print count (table.concat solutions " ")))))

(let [[cmd path opt source domain-file] arg]
  (if (= cmd :queens)
      (io.write (wire.write :ir (. ((. (require :examples.queens) :build)
                                     (tonumber path) (= opt :bad)) :m)))
      (let [m (wire.read :ir (runner.read-file path))]
        (case cmd
          :boards (boards m (tonumber opt))
          :replay (io.write (replay.replay m (wire.read :trace (runner.read-file opt))))
          :relation (io.write (replay.relation m source domain-file))
          :counter-relation (io.write (replay.relation m source domain-file))
          :steering (steering m (wire.read :trace (runner.read-file opt)))
          :models (let [q (require :verification.quint.quint)
                        tla (require :verification.tla.tla)
                        d (f.dofile domain-file)
                        (model cfg) (tla.model m d)]
                    (each [name data (pairs {:model.qnt (q.model m d)
                                            :checks.tsv (q.checks m)
                                            :verify.tsv (q.verify m d.steps)
                                            :Machine.tla model :Machine.cfg cfg
                                            :Induction.cfg (cfg:gsub "INIT Init" "INIT Induction")})]
                      (with-open [file (assert (io.open (.. opt "/" name) :w))]
                        (file:write data))))
          _ (error "unknown bridge command")))))

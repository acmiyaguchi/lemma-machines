;; Cross-check native progress verdicts with TLC on the compiled Chord graph.
(local fennel (require :fennel))
(set fennel.path (.. "./hosts/fennel/src/?.fnl;./?.fnl;" fennel.path))
(set fennel.macro-path (.. "./hosts/fennel/src/?.fnl;" fennel.macro-path))
(local progress (require :verification.exploration.progress))
(local tla (require :verification.tla.progress))
(local chord (require :examples.chord.machine))
(local contract (require :examples.chord.progress))
(local history (require :examples.chord.traces.history))
(local lib (require :examples.lib))

(for [r 2 3]
  (let [machine (chord.corrected r)
        joined (history.play machine [:join-2-via-1])]
    (each [_ scheduled (ipairs [false true])]
      (let [graph (progress.graph machine (contract.spec r scheduled))
            hit (progress.check graph)
            ;; One reachable start suffices to refute convergence. Keep
            ;; all reachable starts for the positive scheduled claim.
            start (when (not scheduled)
                    (assert (accumulate [found nil _ i (ipairs graph.roots)]
                              (if (= (lib.key (. graph.nodes i :path :state) machine.m.state)
                                     (lib.key joined.state machine.m.state)) i found))
                            "missing post-join state"))
            (model cfg) (tla.model graph start)]
        (assert (= (not hit) scheduled) "unexpected native verdict")
        (when hit
          (let [node (accumulate [path hit.path _ tag (ipairs hit.loop)]
                       (history.step machine path tag))]
            (print (.. "native loop starts after " hit.path.depth " steps"))
            (lib.replay machine node)))
        (assert (= scheduled (tla.run model cfg true)) "unexpected TLC verdict")
        (print (.. (+ r 2) " peers: native and TLC "
                   (if scheduled (.. "converge from " (length graph.roots) " starts with draining")
                       "find a fair counterexample (TLC starts after join-2-via-1)")))))))

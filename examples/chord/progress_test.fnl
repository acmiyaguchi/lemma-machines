;; Independent notification-loss witness and exhaustive progress checks.
(local progress (require :verification.exploration.progress))
(local spec (require :examples.chord.progress))
(local protocol (require :examples.chord.machine))
(local history (require :examples.chord.traces.history))
(local topology (require :examples.chord.contract))
(local lib (require :examples.lib))

(describe "Chord convergence after churn"
  (fn []
    (it "can repeatedly overwrite peer 2's notification"
      (fn []
        (let [m (protocol.corrected 2)
              start (history.play m [:join-2-via-1])]
          (var node start)
          (each [i tag (ipairs [:stabilize-2 :stabilize-1 :notify-3 :stabilize-3
                                :notify-4 :stabilize-4 :notify-1])]
            (set node (history.step m node tag))
            (assert.is_false (. (topology.inspect node.state 4 2) :ideal))
            (assert.are.equal (if (= i 1) 2 (= i 2) 1 0) node.state.mail3))
          (assert.same start.state node.state)
          (lib.verify-trace m (lib.capture m node)))))
    (each [r count (ipairs [2577 17851])]
      (let [slots (+ r 1)]
        (it (.. "distinguishes fair tags from draining with " slots " slots")
          (fn []
            (let [m (protocol.corrected slots)
                  graph (progress.graph m (spec.spec slots false))
                  hit (assert (progress.check graph))
                  scheduled (progress.graph m (spec.spec slots true))]
              (assert.are.equal count (length graph.roots))
              (assert.are.equal count (length scheduled.roots))
              (assert.is_false hit.terminal)
              (assert.is_false (. (topology.inspect hit.path.state (+ slots 2) slots) :ideal))
              ;; Independently check fairness on the actual repeated walk.
              (let [taken (collect [_ tag (ipairs hit.loop)] tag true)]
                (var node hit.path)
                (each [_ tag (ipairs hit.loop)]
                  (each [_ input (ipairs m.d.inputs)]
                    (when (and (not (input.type:match "^join"))
                               (not (input.type:match "^fail"))
                               (> (length (m.api.enabled node.state input)) 0))
                      (assert.truthy (. taken input.type))))
                  (set node (history.step m node tag)))
                (assert.same hit.path.state node.state)
                (lib.verify-trace m (lib.capture m node)))
              (assert.is_nil (progress.check scheduled)))))))))

(describe "notification identity"
  (fn []
    (local delivery (require :examples.chord.delivery))
    (local m (protocol.corrected 2))
    (fn observe [tags issued]
      (delivery.observe m (history.play m tags) issued))
    (it "cannot discharge a replaced obligation by delivering a later notification"
      (fn []
        (let [tags [:join-2-via-1 :stabilize-2 :stabilize-1 :notify-3]]
          (assert.same {:issued 2 :sender 2 :receiver 3 :status :replaced :resolved 3}
                       (observe tags 2))
          (assert.are.equal :delivered (. (observe tags 3) :status)))
        (let [tags [:stabilize-1 :stabilize-1 :notify-3]]
          (assert.are.equal :replaced (. (observe tags 1) :status))
          (assert.are.equal :delivered (. (observe tags 2) :status)))))
    (it "distinguishes pending work from receiver failure and sender failure"
      (fn []
        (assert.are.equal :pending (. (observe [:stabilize-1] 1) :status))
        (assert.are.equal :delivered
          (. (observe [:join-2-via-1 :stabilize-2 :fail-2 :notify-3] 2) :status))
        (let [tags [:join-2-via-1 :stabilize-2 :notify-3 :stabilize-1 :follow-1 :fail-2]]
          (assert.has_error #(observe tags 4))
          (assert.are.equal :cancelled (. (observe tags 5) :status)))))))

;; Deterministic logical clock for five peers. The compiled machine owns
;; lists, failure detection and pending work. The scheduler chooses when
;; to start a query and when a saved operation gets its next turn.
(local lib (require :examples.lib))
(local history (require :examples.chord.traces.history))
(local topology (require :examples.chord.contract))
(local M {})

(fn M.check [s r]
  (let [v (topology.inspect s (+ r 2) r)]
    (assert v.invariant "missing live successor or too few principals")
    (assert v.ordered-lists "invalid extended successor list")
    (assert v.structural "expected one ordered ring reachable from every member")
    v))

(fn M.schedule [machine]
  (let [due {}
        ticks []
        plan {0 :join-2-via-1 1 :stabilize-2 2 :stabilize-4
              6 :stabilize-1 10 :stabilize-5 12 :fail-2}]
    (var now 0)
    (var node (history.root machine))
    (fn dispatch [tag]
      (let [before node.state]
        (set node (history.step machine node tag))
        (table.insert ticks now)
        (M.check node.state 3)
        (for [i 1 5]
          (let [field (.. :mail i)
                work (. node.state field)]
            (when (not= work (. before field))
              (tset due i (when (> work 0) (+ now 3))))))))
    (fn tick [?tag]
      ;; Deliver in ID order before the external choice for this tick.
      (for [i 1 5]
        (when (= now (. due i))
          (dispatch (.. (if (> (. node.state (.. :mail i)) 5) "follow-" "notify-") i))))
      (when ?tag (dispatch ?tag))
      (set now (+ now 1)))
    (fn drain []
      (while (next due) (tick)))
    (while (<= now 12) (tick (. plan now)))
    (assert (= node.state.mail1 5) "expected a notification spanning the failure")
    (assert (not (. (M.check node.state 3) :ideal)) "no repair needed")
    (drain)
    ;; With membership fixed, give each live peer a turn and deliver
    ;; both parts of its work before letting the next peer start.
    (var rounds 0)
    (while (not (. (M.check node.state 3) :ideal))
      (assert (< rounds 5) "maintenance did not converge in five rounds")
      (set rounds (+ rounds 1))
      (for [i 1 5]
        (when (> (. node.state (.. :succ i "-1")) 0)
          (tick (.. "stabilize-" i))
          (drain))))
    (values node ticks rounds)))

(fn M.replay [machine trace]
  (let [path (lib.verify-trace machine trace)]
    (each [_ node (ipairs path)] (M.check node.state 3))
    path))

M

;; Capture a sequence of actual compiled peer operations. The same node
;; representation lets search witnesses use the standard v1 replay path.
(local lib (require :examples.lib))
(local topology (require :examples.chord.contract))
(local interp (require :verification.reference.interpreter))
(local runner (require :verification.fixtures.runner))
(local M {})

;; Figure 8, following the event order of CounterAtMostOneRing in
;; chordfull.als. Rotate the IDs 25, 31, 60, 19 to 1, 2, 3, 4.
(set M.published
     [:join-3-via-1 :stabilize-3 :notify-1 :stabilize-1 :notify-3 :reconcile-1 :reconcile-3
      :join-2-via-1 :stabilize-2 :notify-3 :stabilize-1 :notify-2
      :join-4-via-3 :stabilize-4 :notify-1 :stabilize-3 :notify-4
      :fail-2 :fail-4 :update-1 :update-3])

(fn M.root [machine]
  {:state (machine.api.initial) :depth 0 :choice 1})

(fn M.step [machine prev tag]
  (let [index (assert (accumulate [idx nil k row (ipairs machine.d.inputs) &until idx]
                        (when (= row.type tag) k)) tag)
        input (. machine.d.inputs index)
        names (machine.api.enabled prev.state input)]
    (assert (= 1 (length names)) (.. "disabled or ambiguous " tag))
    (let [(state action) (machine.api.step-with-action prev.state input)]
      (assert (and (= action (. names 1)) (machine.d.contains? state)) tag)
      {: state : prev :depth (+ 1 prev.depth) :choice index})))

(fn M.play [machine tags]
  (accumulate [node (M.root machine) _ tag (ipairs tags)] (M.step machine node tag)))

(fn M.shortest [machine]
  ;; Stop at the first split with an empty channel. A shorter prefix
  ;; ending with a pending notification is also a valid local state.
  (let [stats {:examined 0}
        (states drained) (lib.search machine
                           (fn [s node]
                             (set stats.examined (+ 1 stats.examined))
                             (when (> (. (topology.inspect s 4 2) :cycles) 1)
                               (when (not stats.first) (set stats.first node))
                               (= s.target 0))))]
    (assert drained "no completed split")
    (values drained stats.first states stats.examined)))

(fn M.split [machine node]
  ;; Judge both trajectories separately. Reproducing the last field values
  ;; alone would leave open whether they mean one ring or several.
  (let [(path trace) (lib.replay machine node)
        h (interp.load machine.m)]
    (var ref (interp.initial h []))
    (for [i 2 (length path)]
      (set ref (interp.step h ref (. machine.d.inputs (. path i :choice))))
      (assert (not (runner.first-difference :state (. path i :state) ref))))
    (each [_ state (ipairs [node.state ref])]
      (let [v (topology.inspect state 4 2)]
        (assert (and (= v.cycles 2) (not v.structural)) "expected two rings")))
    (values path trace)))

M

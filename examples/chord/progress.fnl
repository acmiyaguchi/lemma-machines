;; After churn, compare fair operation selection with serialized maintenance.
(local topology (require :examples.chord.contract))
(local M {})

(fn M.spec [r scheduled]
  (let [n (+ r 2)
        exclude []
        drain []
        turns []]
    (for [i 1 n]
      (table.insert exclude (.. "fail-" i))
      (for [j 1 n]
        (when (not= i j) (table.insert exclude (.. "join-" i "-via-" j))))
      (table.insert drain (.. "follow-" i)))
    (for [i 1 n]
      (table.insert drain (.. "notify-" i))
      (table.insert turns (.. "stabilize-" i)))
    {: exclude
     :eventually-always (fn [s] (. (topology.inspect s n r) :ideal))
     :fairness (if scheduled :none :strong)
     :scheduler (when scheduled {: drain :round-robin turns})}))

M

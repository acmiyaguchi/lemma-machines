;; Agreement in single-decree Paxos. The declaration is problems/paxos.fnl.
(local lib (require :examples.lib))
(local M {})

(fn M.build [mutant]
  (lib.problem :paxos {:state {:promise [0 2] :proposal [0 2] :reply [0 3] :vote [0 2]}}
    ;; The fault proposes on the second ballot without reading earlier votes.
    [(when mutant ["(or (= b 1) (= reply 1) (= reply (+ v 1)))" "true"])]))

;; Read only durable 2b messages. Derive majorities by counting voters,
;; independently of the quorum enumeration that generates phase 2a.
(fn observe [s]
  (var code 0)
  (var weight 1)
  (local chosen {})
  (for [ballot 1 2]
    (let [counts [0 0]]
      (for [a 1 3]
        (let [v (. s (.. "vote" ballot "-" a))]
          (set code (+ code (* weight v)))
          (set weight (* weight 3))
          (when (> v 0) (tset counts v (+ 1 (. counts v))))))
      (each [v n (ipairs counts)]
        (when (>= n 2) (tset chosen v true)))))
  (values (+ code (if (. chosen 1) 729 0) (if (. chosen 2) 1458 0)) chosen))

(fn preserves [s t]
  (each [name old (pairs s)]
    (if (name:match "^promise")
        (assert (<= old (. t name)) "promise regressed")
        (and (not= old 0) old)
        (assert (= old (. t name)) "sent message was changed")))
  (let [(_ before) (observe s)
        (_ after) (observe t)]
    (each [v (pairs before)] (assert (. after v) "lost a chosen value"))))

(fn conflict [s]
  (let [(_ chosen) (observe s)] (and (. chosen 1) (. chosen 2))))

(fn M.run []
  (let [projections {}
        count (lib.search (M.build false)
                (fn [s]
                  (let [(code chosen) (observe s)]
                    (assert (<= (lib.size chosen) 1) "agreement failed")
                    (tset projections code true)
                    false))
                nil preserves)]
    (print count "states" (lib.size projections) "vote and choice projections")
    (assert (= count 3921))
    (assert (= 169 (lib.size projections)))
    (lib.compare :Votes projections))
  (let [bad (M.build true)
        (_ hit) (lib.search bad conflict nil preserves)]
    (lib.replay bad hit)))

M

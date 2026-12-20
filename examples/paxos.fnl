;; Two ballots. Each possible message has a permanent slot. Promise and value
;; indices start at one so zero represents absence, including no prior vote.
(local lib (require :examples.lib))
(local M {})
(local quorums [[1 2] [1 3] [2 3] [1 2 3]])

(fn M.build [mutant]
  (let [b (lib.machine :paxos)]
    (for [a 1 3] (b.field (.. "promise" a) 0 0 2))
    (for [ballot 1 2]
      (let [request (.. "request" ballot)
            proposal (.. "proposal" ballot)]
        (b.field request 0 0 1)
        (b.field proposal 0 0 2)
        (b.action (.. "send1a-" ballot) "true" (.. ":" request " 1"))
        (for [a 1 3]
          (let [promise (.. "promise" a)
                reply (.. "reply" ballot a)
                vote (.. "vote" ballot a)]
            (b.field reply 0 0 3)
            (b.field vote 0 0 2)
            ;; A valid 1b on the second ballot can only report ballot one.
            (b.action (.. "send1b-" ballot "-" a)
                      (.. "(and (= state." request " 1) (< state." promise " " ballot "))")
                      (.. ":" promise " " ballot " :" reply " "
                          (if (= ballot 1) "1" (.. "(+ 1 state.vote1" a ")"))))
            (b.action (.. "send2b-" ballot "-" a)
                      (.. "(and (> state." proposal " 0) (<= state." promise " " ballot "))")
                      (.. ":" promise " " ballot " :" vote " state." proposal))))
        (each [_ q (ipairs quorums)]
          (for [v 1 2]
            (let [tests [(.. "(= state." proposal " 0)")]]
              (each [_ a (ipairs q)]
                (let [r (.. "state.reply" ballot a)]
                  (table.insert tests (.. "(> " r " 0)"))
                  (when (and (= ballot 2) (not mutant))
                    (table.insert tests (.. "(or (= " r " 1) (= " r " " (+ v 1) "))")))))
              (b.action (.. "send2a-" ballot "-" v "-q" (table.concat q))
                        (.. "(and " (table.concat tests " ") ")") (.. ":" proposal " " v)))))))
    (b.build)))

;; Read only durable 2b messages. Derive majorities by counting voters,
;; independently of the quorum enumeration that generates phase 2a.
(fn observe [s]
  (var code 0)
  (var weight 1)
  (local chosen {})
  (for [ballot 1 2]
    (let [counts [0 0]]
      (for [a 1 3]
        (let [v (. s (.. "vote" ballot a))]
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
        (not= old 0)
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

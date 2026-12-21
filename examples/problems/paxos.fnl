;; Two ballots and three acceptors. Each possible message has a permanent slot.
;; Zero means absent, so a reply of one is a promise with no earlier vote and
;; v + 1 reports a vote for v.
(import-macros {: defmachine} :lemma-machines.macros)
(defmachine paxos
  (const ballots 2)
  (const acceptors 3)
  (state {:promise (array acceptors int)
          :request (array ballots bool) :proposal (array ballots int)
          :reply (array ballots (array acceptors int)) :vote (array ballots (array acceptors int))})
  (init [] {:promise 0 :request false :proposal 0 :reply 0 :vote 0})
  (for [b 1 ballots]
    (input [:send1a b])
    (action [:do-send1a b] [:send1a b] true {:request (put state.request b true)})
    (for [a 1 acceptors]
      (input [:send1b b a]) (input [:send2b b a])
      (on [:send1b b a] (and (at state.request b) (< (at state.promise a) b))
        ;; A valid 1b on the second ballot can only report ballot one.
        (action [:do-send1b b a]
          {:promise (put state.promise a b)
           :reply (put state.reply b
                       (put (at state.reply b) a (if (= b 1) 1 (+ 1 (at (at state.vote 1) a)))))}))
      (on [:send2b b a] (and (> (at state.proposal b) 0) (<= (at state.promise a) b))
        (action [:do-send2b b a]
          {:promise (put state.promise a b)
           :vote (put state.vote b (put (at state.vote b) a (at state.proposal b)))})))
    ;; Each quorum is every acceptor but one, or all of them when none is left out.
    (for [v 1 2 without 0 acceptors]
      (input [:send2a b v :without without])
      (on [:send2a b v :without without] (= (at state.proposal b) 0)
        (action [:do-send2a b v :without without]
          (and (for [a 1 acceptors :when (not= a without)]
                 (let [reply (at (at state.reply b) a)]
                   (and (> reply 0) (or (= b 1) (= reply 1) (= reply (+ v 1)))))))
          {:proposal (put state.proposal b v)})))))

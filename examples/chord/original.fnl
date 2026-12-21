;; The published protocol. Stabilization and delivery of its notification are
;; separate steps, and the network holds at most one undelivered notification,
;; so joins, failures and local repairs can interleave with that delivery.
;; Zero means no pointer. A nonzero first successor means membership.
(import-macros {: defmachine} :lemma-machines.macros)

(defmachine chord-original
  (const n 4)
  ;; Start from peers 1 and 3, or from peer 1 alone as in Figure 8.
  (const pair true)
  (state {:succ (array n (array 2 int)) :pred (array n int) :sender int :target int})

  (for [i 1 n]
    (for [j 1 n :when (not= i j)] (input [:join i :via j]))
    (input [:stabilize i]) (input [:notify i]) (input [:fail i])
    (input [:update i]) (input [:flush i]) (input [:reconcile i]))

  (defn between [lo int x int hi int]
    (if (< lo hi) (and (< lo x) (< x hi)) (or (< lo x) (< x hi))))

  (init []
    {:succ (for [i 1 n]
             (for [k 1 2]
               (if pair (if (= i 1) (if (= k 1) 3 1)
                            (= i 3) (if (= k 1) 1 3)
                            0)
                   (if (and (= i 1) (= k 1)) 1 0))))
     :pred (for [i 1 n] (if (not pair) 0 (= i 1) 3 (= i 3) 1 0))
     :sender 0 :target 0})

  (for [i 1 n]
    ;; Copy only the contact's head.
    (for [j 1 n :when (not= i j)]
      (on [:join i :via j] (= (at (at state.succ i) 1) 0)
        (let [head (at (at state.succ j) 1)]
          (action [:do-join i :via j]
                  (and (not= head 0) (not= (at (at state.succ head 0) 1) 0) (between j i head))
                  {:succ (put state.succ i (put (at state.succ i) 1 head))}))))

    (on [:stabilize i] (and (not= (at (at state.succ i) 1) 0) (= state.target 0))
      (let [heads (for [p 1 n] (at (at state.succ p) 1))
            head (at heads i)
            other (at state.pred head 0)
            chosen (if (and (not= (at heads other 0) 0) (between i other head)) other head)]
        (action [:do-stabilize i] (not= (at heads head 0) 0)
                {:succ (put state.succ i (put (at state.succ i) 1 chosen))
                 :sender i :target chosen})))

    (on [:notify i] (= state.target i)
      (let [old (at state.pred i)]
        (action [:do-notify i]
                {:pred (put state.pred i
                            (if (and (not= (at (at state.succ i) 1) 0)
                                     (or (= old 0) (between old state.sender i)))
                                state.sender old))
                 :sender 0 :target 0})))

    ;; Every member must keep a live entry, judged from its own two entries.
    (on [:fail i] (not= (at (at state.succ i) 1) 0)
      (let [heads (for [p 1 n] (at (at state.succ p) 1))]
        (action [:do-fail i]
                (and (not= (at heads i) (at (at state.succ i) 2))
                     (for [p 1 n]
                       (let [head (at heads p)
                             backup (at (at state.succ p) 2)]
                         (and (or (not= head i) (not= (at heads backup 0) 0))
                              (or (not= backup i) (not= (at heads head 0) 0))))))
                {:succ (put state.succ i 0) :pred (put state.pred i 0)})))

    ;; Update, Flush and Reconcile are omitted where they would change nothing.
    (on [:update i] (not= (at (at state.succ i) 1) 0)
      (let [mine (at state.succ i)]
        (action [:do-update i]
                (and (= (at (at state.succ (at mine 1) 0) 1) 0) (not= (at mine 2) 0))
                {:succ (put state.succ i (put (put mine 1 (at mine 2)) 2 0))})))
    (on [:flush i] (not= (at (at state.succ i) 1) 0)
      (let [old (at state.pred i)]
        (action [:do-flush i] (and (not= old 0) (= (at (at state.succ old 0) 1) 0))
                {:pred (put state.pred i 0)})))
    (on [:reconcile i] (not= (at (at state.succ i) 1) 0)
      (let [mine (at state.succ i)
            head (at mine 1)
            second (at (at state.succ head 0) 1)]
        (action [:do-reconcile i]
                (and (not= second 0) (not= second (at mine 2))
                     (or (not= second head) (= head i)))
                {:succ (put state.succ i (put mine 2 second))})))))

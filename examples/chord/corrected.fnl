;; Ring maintenance after Zave's correction. A peer has one status and one saved
;; ID, both kept in mail: zero is idle, an ID is a notification from that peer,
;; and n + ID is a candidate waiting for its second query. A new notification
;; replaces the receiver's old work, as in correctChord.
;; Zero means no pointer. A nonzero first successor means membership.
(import-macros {: defmachine} :lemma-machines.macros)

(defmachine chord-corrected
  (const r 3)
  (const n (+ r 2))
  (state {:succ (array n (array r int)) :pred (array n int) :mail (array n int)})

  (for [i 1 n]
    (for [j 1 n :when (not= i j)] (input [:join i :via j]))
    (input [:fail i]) (input [:stabilize i]) (input [:follow i]) (input [:notify i]))

  ;; Clockwise from lo, x comes strictly before hi. The interval from an ID to
  ;; itself holds every other ID.
  (defn between [lo int x int hi int]
    (if (< lo hi) (and (< lo x) (< x hi)) (or (< lo x) (< x hi))))
  ;; The k-th peer clockwise from i when every peer except 2 is live.
  (defn live-after [i int k int]
    (let [place (+ (if (= i 1) 1 (- i 1)) k)
          wrapped (if (> place (- n 1)) (- place (- n 1)) place)]
      (if (= wrapped 1) 1 (+ wrapped 1))))

  ;; Four or five peers form an ideal ring. Its last successor is also the
  ;; predecessor, because r + 1 peers are live.
  (init []
    {:succ (for [i 1 n] (for [k 1 r] (if (= i 2) 0 (live-after i k))))
     :pred (for [i 1 n] (if (= i 2) 0 (live-after i r)))
     :mail 0})

  (for [i 1 n]
    ;; Copy the contact's whole list.
    (for [j 1 n :when (not= i j)]
      (on [:join i :via j]
          (and (= (at (at state.succ i) 1) 0)
               (not= (at (at state.succ j) 1) 0)
               (between j i (at (at state.succ j) 1)))
        (action [:do-join i :via j]
                {:succ (put state.succ i (at state.succ j))
                 :pred (put state.pred i j)})))

    ;; With n = r + 2, a permitted failure leaves r + 1 peers. Every survivor
    ;; must be a live principal before it, and keep some entry other than i.
    (on [:fail i] (not= (at (at state.succ i) 1) 0)
      (action [:do-fail i]
              (and (for [p 1 n :when (not= p i)]
                     (and (not= (at (at state.succ p) 1) 0)
                          (or (for [k 1 r] (not= (at (at state.succ p) k) i)))
                          ;; No list skips p between neighboring entries.
                          (for [q 1 n k 1 r]
                            (not (between (if (= k 1) q (at (at state.succ q) (- k 1)))
                                          p
                                          (at (at state.succ q) k)))))))
              {:succ (put state.succ i 0)
               :pred (put state.pred i 0)
               :mail (put state.mail i 0)}))

    ;; Read the head once. On timeout drop it, shift the list and pad with the
    ;; ID after the old tail. A closer predecessor is saved for a second
    ;; query, which checks that it is alive. Otherwise notify the head.
    (on [:stabilize i] (and (not= (at (at state.succ i) 1) 0) (= (at state.mail i) 0))
      (let [heads (for [p 1 n] (at (at state.succ p) 1))
            mine (at state.succ i)
            head (at mine 1)
            tail (at mine r)
            alive (not= (at heads head 0) 0)
            candidate (at state.pred head 0)
            closer (and alive (between i candidate head))]
        (action [:do-stabilize i]
                {:succ (put state.succ i
                            (for [k 1 r]
                              (if alive (if (= k 1) head (at (at state.succ head 0) (- k 1)))
                                  (< k r) (at mine (+ k 1))
                                  (if (= tail n) 1 (+ tail 1)))))
                 :mail (put (put state.mail i (if closer (+ n candidate) 0))
                            (if closer 0 alive head (at mine 2))
                            i)})))

    ;; The candidate may have failed since the first query. Then keep the
    ;; refreshed list and notify the old head.
    (on [:follow i] (and (not= (at (at state.succ i) 1) 0) (> (at state.mail i) n))
      (let [saved (- (at state.mail i) n)
            mine (at state.succ i)
            alive (not= (at (at state.succ saved 0) 1) 0)]
        (action [:do-follow i] (between i saved (at mine 1))
                {:succ (put state.succ i
                            (for [k 1 r]
                              (if alive (if (= k 1) saved (at (at state.succ saved 0) (- k 1)))
                                  (at mine k))))
                 :mail (put (put state.mail i 0) (if alive saved (at mine 1)) i)})))

    (on [:notify i] (and (not= (at (at state.succ i) 1) 0)
                         (> (at state.mail i) 0) (<= (at state.mail i) n))
      (let [sender (at state.mail i)
            old (at state.pred i)]
        (action [:do-notify i]
                {:pred (put state.pred i
                            (if (or (between old sender i) (= (at (at state.succ old 0) 1) 0))
                                sender old))
                 :mail (put state.mail i 0)})))))

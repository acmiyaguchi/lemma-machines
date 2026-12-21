;; Rules over whole queues, written with the machine's own forms.
(defenvironment bounded
  (domain {:waiting {:length (range 0 2) :seq (range 0 3) :note (range 5 5)}
           :recent {:length (range 0 1) :item (range 0 3)}
           :last-seq (range 0 3) :last-note (range 5 5) :next (range 1 4)})
  (inputs {:seq (range 0 4) :note (range 5 5)}))
(defproperty a-taken-line-was-waiting
  (on :take true
      (= (emitted :taken) (- (length pre.waiting) (length post.waiting)))))
(defproperty others-keep-their-order
  (on :take (= (length pre.waiting) 2)
      (let [first (at pre.waiting 1) second (at pre.waiting 2) left (at post.waiting 1)]
        (or (= (length post.waiting) 2)
            (= left.seq (if (= pre.next (+ (default second.seq 0) 1))
                            (if (= post.last.seq (default first.seq 0)) second.seq first.seq)
                            second.seq))))))
(defproperty an-offer-goes-last
  (on :offer true
      (let [line (at post.waiting (length post.waiting))]
        (or (= action :refuse) (= line.seq pre.next)))))
(defproperty never-long (always (<= (length state.waiting) 2)))
(verify queues (under bounded)
  (check a-taken-line-was-waiting others-keep-their-order an-offer-goes-last never-long))

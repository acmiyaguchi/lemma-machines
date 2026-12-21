;; Rules about each step, written against the arrays the machine declares.
(defenvironment bounded
  (domain {:spent (range 0 8)})
  (inputs {:cost (range 0 2)}))
(defproperty each-finished-worker-is-reported
  (on :free true
      (= (emitted :stopped)
         (- (count pre.busy) (count (for [i 1 n] (and (at pre.busy i) (at post.busy i))))))))
(defproperty a-start-fills-one-slot
  (on :assign true
      (= (count post.busy) (+ (count pre.busy) (emitted :start)))))
(defproperty eventually-bounded (always (<= (count state.busy) n)))
(verify dispatch (under bounded)
  (check each-finished-worker-is-reported a-start-fills-one-slot eventually-bounded))

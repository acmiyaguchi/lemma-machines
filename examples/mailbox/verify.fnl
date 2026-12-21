;; Rules about each call, written over the queues themselves.
(defenvironment small
  (stop-outside)
  (domain {:n (range 0 1) :hid (range 0 2) :job (range 1 2)
           :steering {:length (range 0 2) :item (range 1 3)}
           :follow-up {:length (range 0 2) :item (range 1 3)} :first-up (range 1 3)
           :jobs {:length (range 0 2) :id (range 1 2) :key (range 1 1)}
           :next-job (range 1 3) :next-seq (range 1 4)})
  (inputs {:turn (range 0 1) :hid (range 0 2) :key (range 1 1)}))
(defproperty a-late-release-changes-nothing
  (on :release (not= input.hid pre.hid)
      (and (= post.kind pre.kind) (= (length post.steering) (length pre.steering)) (= (emitted :released) 0))))
(defproperty a-release-ends-the-turn
  (on :release (and (= input.hid pre.hid) (not= pre.kind :none))
      (and (= post.kind :none) (= (emitted :released) 1))))
(defproperty a-pending-turn-goes-before-jobs
  (on :next-job (and (= pre.kind :none) pre.start?) (= post.kind :turn)))
(defproperty every-offer-is-answered
  (on :offer true (= 1 (+ (emitted :admitted) (emitted :refused)))))
(defproperty steering-goes-first
  (on :take (and (= input.queue :follow-up) (> (length pre.steering) 0))
      (= (length post.follow-up) (length pre.follow-up))))
(defproperty a-new-holder-is-not-cancelled
  (on :next-job (= pre.kind :none) (not post.cancel?)))
(verify mailbox (under small)
  (check a-late-release-changes-nothing a-release-ends-the-turn a-pending-turn-goes-before-jobs
         every-offer-is-answered steering-goes-first a-new-holder-is-not-cancelled))

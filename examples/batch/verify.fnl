;; A run never gets stuck before its results are committed.
(defenvironment any-runtime
  (parameters {:n (range 1 3) :cap (range 1 3)})
  (domain {:n (range 1 3) :cap (range 1 3) :next (range 1 4) :active (range 0 3)
           :completed (range 0 3) :last (range 0 3) :cursor (range 0 3)})
  (inputs {:index (range 1 3)}))
(defenvironment children-finish
  (parameters {:n (range 1 3) :cap (range 1 3)})
  (domain {:n (range 1 3) :cap (range 1 3) :next (range 1 4) :active (range 0 3)
           :completed (range 0 3) :last (range 0 3) :cursor (range 0 3)})
  (inputs {:index (range 1 3)})
  (weak-fair :resumed :round :commit))
(defproperty stops-only-when-done (terminal state.done?))
(defproperty commit-is-final (on :commit true (and post.done? (= post.last pre.last))))
(defproperty reaching-commit-finishes (leads-to (= state.phase :commit) state.done?))
(defproperty cancelling-finishes (leads-to (= state.phase :cancel) state.done?))
(defproperty finished-run-never-yields
  (on :round (= pre.completed pre.n) (not= post.phase :yield)))
(verify batch (under any-runtime)
  (check stops-only-when-done commit-is-final finished-run-never-yields))
(verify batch (under children-finish) (check reaching-commit-finishes cancelling-finishes))

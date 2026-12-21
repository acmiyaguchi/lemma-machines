;; Quint shape regression (issue #1): both shapes at once, a zero-parameter
;; init and a single state field.

(import-macros {: defmachine} :lemma-machines.macros)

(defmachine nullary-single
  (state {:n int})
  (input :tick {})
  (init [] {:n 0})
  (action tick :tick (< state.n 2) {:n (+ state.n 1)})
  (invariant n-in-range (and (>= state.n 0) (<= state.n 2))))

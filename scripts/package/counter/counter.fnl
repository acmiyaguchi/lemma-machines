;; External application's counter, shared by the compile and verifier tests.
(import-macros {: defmachine} :lemma-machines.macros)

(defmachine counter
  (state {:n int :limit int})
  (input :tick {})
  (init [limit int] (requires (> limit 0)) {:n 0 :limit limit})
  (action increment :tick (< state.n state.limit) {:n (+ state.n 1)})
  (invariant bounded (and (>= state.n 0) (<= state.n state.limit))))

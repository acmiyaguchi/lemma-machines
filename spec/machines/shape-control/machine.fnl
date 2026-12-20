;; Control for the Quint shape regressions (issue #1): a parameter and two
;; state fields, the shape the adapter always handled. nullary-init,
;; single-field and nullary-single each change one thing from this machine,
;; so a failure there and not here isolates the shape. The fixtures in
;; spec/machines/fixtures/cases/shapes.fnl assert its observations.

(import-macros {: defmachine} :lemma-machines.macros)

(defmachine shape-control
  (state {:n int :on bool})
  (input :tick {})
  (input :toggle {})
  (init [start int] (requires (>= start 0)) {:n start :on true})
  (action tick :tick (and state.on (< state.n 3)) {:n (+ state.n 1)})
  (action toggle :toggle true {:on (not state.on)})
  (invariant n-in-range (and (>= state.n 0) (<= state.n 3))))

;; Quint shape regression (issue #1): shape-control with a zero-parameter
;; init and a zero-parameter helper. The model must define initOk, initial
;; and the helper as vals and name them without parens, since Quint rejects
;; an empty parameter list (QNT000). Fennel still calls (m.initial).

(import-macros {: defmachine} :lemma-machines.macros)

(defmachine nullary-init
  (state {:n int :on bool})
  (input :tick {})
  (input :toggle {})
  (defn cap [] 3)
  (init [] (requires (< 0 (cap))) {:n 0 :on true})
  (action tick :tick (and state.on (< state.n (cap))) {:n (+ state.n 1)})
  (action toggle :toggle true {:on (not state.on)})
  (invariant n-in-range (and (>= state.n 0) (<= state.n 3))))

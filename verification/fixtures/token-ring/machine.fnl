;; A small array machine for the model adapters: a computed read, a computed
;; write and a claim over every element. Exactly one seat holds the token.
(import-macros {: defmachine} :lemma-machines.macros)
(defmachine token-ring
  (const n 3)
  (state {:held (array n bool) :seat int :passes (array n int)})
  (input :pass {:to int})
  (init [] {:held (for [i 1 n] (= i 1)) :seat 1 :passes 0})
  (action pass :pass
          (and (not (at state.held input.to true)) (< (at state.passes state.seat 2) 2))
          {:held (put (put state.held state.seat false) input.to true)
           :seat input.to
           :passes (put state.passes state.seat (+ (at state.passes state.seat 0) 1))})
  (invariant one-holder (and (for [i 1 n] (= (at state.held i) (= state.seat i)))))
  (invariant seat-in-range (and (>= state.seat 1) (<= state.seat n)))
  (invariant passes-bounded
    (and (for [i 1 n] (and (>= (at state.passes i) 0) (<= (at state.passes i) 2))))))

;; A small dispatcher for the model adapters: arrays in state, inputs, outputs
;; and a helper, conditional outputs, first, count, max, a constant product and
;; a name used several times. Workers take jobs up to a cost budget.
(import-macros {: defmachine} :lemma-machines.macros)
(defmachine dispatch
  (const n 2)
  (state {:busy (array n bool) :spent int})
  (input :assign {:cost int})
  (input :free {:done (array n bool)})
  (output :start {:worker int})
  (output :stopped {:worker int})
  (output :load {:busy (array n bool)})
  (defn any? [xs (array n bool)] (or (for [i 1 n] (at xs i))))
  (init [] {:busy false :spent 0})
  ;; A job costs three units for each step, and one more when others are busy.
  (on :assign (> input.cost 0)
    (let [slot (first [i 1 n] (not (at state.busy i)) 0)
          price (+ (* 3 input.cost) (if (any? state.busy) 1 0))
          total (+ state.spent price)]
      (choose
        (= slot 0) (action full {})
        (> total 7) (action refuse {})
        :else (action assign {:busy (put state.busy slot true) :spent (max total state.spent)}
                (emit :start {:worker slot})
                (emit :load {:busy (put state.busy slot true)})))))
  (action free :free (any? input.done)
          {:busy (for [i 1 n] (and (at state.busy i) (not (at input.done i))))}
          (for [i 1 n]
            (when (and (at state.busy i) (at input.done i)) (emit :stopped {:worker i}))))
  (invariant spent-in-range (and (>= state.spent 0) (<= state.spent 7)))
  (invariant work-costs (or (not (any? state.busy)) (>= state.spent 3)))
  (invariant busy-costs (<= (* 3 (count state.busy)) (max state.spent 0))))

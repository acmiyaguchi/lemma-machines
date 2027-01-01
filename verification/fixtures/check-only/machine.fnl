;; A checking block for the model adapters: a promise, a record, an event that
;; is no call, and laws over both. Shipped code only counts open tickets.
(import-macros {: defmachine} :lemma-machines.macros)
(defmachine tickets
  (state {:open int :cap int})
  (input :take {:id int})
  (input :finish {:id int})
  (init [cap int] (requires (> cap 0)) {:open 0 : cap})
  (action take :take (< state.open state.cap) {:open (+ state.open 1)})
  (action finish :finish (> state.open 0) {:open (- state.open 1)})
  (checking
    (const n 2)
    (state {:held (array n bool) :closed bool})
    (init (requires (<= cap n)) {:held false :closed false})
    (defn holds? [held (array n bool) id int] (at held id false))
    (assume :take (and (not state.closed) (> input.id 0) (<= input.id n) (not (holds? state.held input.id))))
    (assume :finish (holds? state.held input.id))
    (track :take {:held (put state.held input.id true)})
    (track :finish {:held (put state.held input.id false)})
    (input :close)
    (action close :close (and (= state.open 0) (not state.closed)) {:closed true})
    (invariant counts-held (= state.open (count (for [i 1 n] (at state.held i)))))
    (invariant within-cap (and (> state.cap 0) (<= state.open state.cap) (<= state.cap n)))
    (invariant closed-empty (or (not state.closed) (= state.open 0)))))

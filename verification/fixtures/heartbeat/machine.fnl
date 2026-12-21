;; Steps that change no state. Only their outputs tell a beat, which repeats the
;; same output, from a silent pause or from a model that stutters.
(import-macros {: defmachine} :lemma-machines.macros)
(defmachine heartbeat
  (state {:rate int})
  (input :tick {})
  (input :pause {})
  (output :beat {:rate int :note (option str)})
  (init [rate int] (requires (> rate 0)) {:rate rate})
  (action beat :tick true {}
    (emit :beat {:rate state.rate})
    (emit :beat {:rate state.rate}))
  (action rest :pause true {})
  (invariant positive (and (> state.rate 0) (<= state.rate 2))))

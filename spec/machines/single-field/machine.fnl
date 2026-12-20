;; Quint shape regression (issue #1): one state field and a parameter. The
;; model's STATES must map the field's value set directly, since Quint does
;; not parse a one-element tuple pattern (QNT000).

(import-macros {: defmachine} :lemma-machines.macros)

(defmachine single-field
  (state {:level int})
  (input :raise {:by int})
  (init [start int] (requires (>= start 0)) {:level start})
  (action raise :raise (and (> input.by 0) (<= (+ state.level input.by) 3))
          {:level (+ state.level input.by)})
  (invariant level-in-range (and (>= state.level 0) (<= state.level 3))))

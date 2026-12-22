(import-macros {: defmachine} :lemma-machines.macros)

(defmachine budget
  (state {:phase (enum :ready :running) :left int})
  (input :call {:cost int})
  (input :finished {})
  (output :run {:cost int})
  (init [limit int] (requires (>= limit 0))
    {:phase :ready :left limit})

  (action run :call
    (and (= state.phase :ready) (> input.cost 0) (<= input.cost state.left))
    {:phase :running :left (- state.left input.cost)}
    (emit :run {:cost input.cost}))
  (action finish :finished (= state.phase :running)
    {:phase :ready})

  (invariant never-overspent (>= state.left 0)))

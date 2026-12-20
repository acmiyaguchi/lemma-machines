;; The Hy spelling of the same overlapping actions.
(defmachine clear
  (state {:count int :flag (option bool)})
  (input :clear)
  (init [] {:count 0})
  (action preferred :clear True {:flag None})
  (action fallback :clear True {:flag None}))

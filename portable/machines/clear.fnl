;; Both actions clear the flag, so the final state cannot reveal action order.
(defmachine clear
  (state {:flag (option bool) :count int})
  (input :clear {})
  (init [] {:count 0})
  (action preferred :clear true {:flag nil})
  (action fallback :clear true {:flag nil}))

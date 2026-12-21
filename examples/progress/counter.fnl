;; Waiting is always possible, so reaching the limit requires fairness.
(import-macros {: defmachine} :lemma-machines.macros)

(defmachine counter
  (state {:count int :limit int})
  (input :increment {})
  (input :wait {})
  (init [limit int] (requires (> limit 0))
        {:count 0 :limit limit})
  (action advance :increment (< state.count state.limit)
          {:count (+ state.count 1)})
  (action idle :wait true {:count state.count}))

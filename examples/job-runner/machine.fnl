;; A job runner with bounded retries, one lease per attempt, backoff and a circuit
;; breaker. A result counts only when it carries the current lease.
(import-macros {: defmachine} :lemma-machines.macros)
(defmachine job-runner
  (state {:phase (enum :idle :running :backoff :succeeded :dead :cancelled)
          :circuit (enum :closed :open :half)
          :attempts int :max int :fails int :wait int :lease int
          :error (option str)})
  (input :start {})
  (input :result {:lease int :ok? bool :fatal? bool :error (option str)})
  (input :tick {})
  (input :cancel {})
  (init [max int] (requires (> max 0))
        {:phase :idle :circuit :closed :attempts 0 :max max :fails 0 :wait 0 :lease 0})
  (defn mine? [a int b int] (= a b))
  (defn trip? [circuit str fails int] (or (= circuit :half) (>= (+ fails 1) 2)))
  (action begin :start
          (and (= state.phase :idle) (not= state.circuit :open))
          {:phase :running :attempts (+ state.attempts 1) :lease (+ state.lease 1)})
  (action stale :result
          (or (not= state.phase :running) (not (mine? input.lease state.lease))) {})
  (action succeed :result
          (and (= state.phase :running) (mine? input.lease state.lease) input.ok?)
          {:phase :succeeded :circuit :closed :fails 0 :error nil})
  (action die :result
          (and (= state.phase :running) (mine? input.lease state.lease) (not input.ok?)
               (or input.fatal? (>= state.attempts state.max)))
          {:phase :dead :error (default input.error "unknown")})
  (action retry :result
          (and (= state.phase :running) (mine? input.lease state.lease) (not input.ok?)
               (not input.fatal?) (< state.attempts state.max))
          {:phase :backoff :wait 2 :fails (+ state.fails 1)
           :circuit (if (trip? state.circuit state.fails) :open state.circuit)
           :error input.error})
  (action wait-tick :tick (and (= state.phase :backoff) (> state.wait 1))
          {:wait (- state.wait 1)})
  (action wake :tick (and (= state.phase :backoff) (<= state.wait 1))
          {:phase :idle :wait 0 :circuit (if (= state.circuit :open) :half state.circuit)})
  (action cancel :cancel
          (or (= state.phase :idle) (= state.phase :running) (= state.phase :backoff))
          {:phase :cancelled})
  (invariant attempts-bounded (and (>= state.attempts 0) (<= state.attempts state.max)))
  (invariant wait-in-range (and (>= state.wait 0) (<= state.wait 2)))
  (invariant fails-bounded (and (>= state.fails 0) (<= state.fails state.attempts)))
  (invariant running-counts-attempt (or (not= state.phase :running) (< state.fails state.attempts)))
  (invariant lease-tracks-attempts (= state.lease state.attempts))
  (invariant dead-has-reason (or (not= state.phase :dead) (some? state.error)))
  (invariant open-only-waiting
             (or (not= state.circuit :open) (= state.phase :backoff) (= state.phase :cancelled)))
  (invariant idle-has-budget (or (not= state.phase :idle) (< state.attempts state.max)))
  (invariant backoff-has-budget (or (not= state.phase :backoff) (< state.attempts state.max))))

;; Handwritten expectations for the job runner. A result with an old lease is
;; accepted and changes nothing, which no state invariant can require.
{:category :job-runner
 :machine :examples/job-runner/machine.fnl
 :cases [{:id :job-runner/initial :quint-domain? true :init [2]
          :post {:phase :idle :circuit :closed :attempts 0 :max 2 :fails 0 :wait 0 :lease 0}}
         {:id :job-runner/old-lease-is-ignored :quint-domain? true
          :pre {:phase :running :circuit :closed :attempts 2 :max 3 :fails 1 :wait 0 :lease 2}
          :input {:type :result :lease 1 :ok? true :fatal? false} :enabled [:stale]
          :post {:phase :running :circuit :closed :attempts 2 :max 3 :fails 1 :wait 0 :lease 2}}
         {:id :job-runner/second-failure-opens-the-circuit :quint-domain? true
          :pre {:phase :running :circuit :closed :attempts 2 :max 3 :fails 1 :wait 0 :lease 2}
          :input {:type :result :lease 2 :ok? false :fatal? false :error "e"} :enabled [:retry]
          :post {:phase :backoff :circuit :open :attempts 2 :max 3 :fails 2 :wait 2 :lease 2 :error "e"}}
         {:id :job-runner/last-failure-gives-a-reason :quint-domain? true
          :pre {:phase :running :circuit :closed :attempts 1 :max 1 :fails 0 :wait 0 :lease 1}
          :input {:type :result :lease 1 :ok? false :fatal? false} :enabled [:die]
          :post {:phase :dead :circuit :closed :attempts 1 :max 1 :fails 0 :wait 0 :lease 1 :error "unknown"}}
         {:id :job-runner/wake-half-opens :quint-domain? true
          :pre {:phase :backoff :circuit :open :attempts 2 :max 3 :fails 2 :wait 1 :lease 2 :error "e"}
          :input {:type :tick} :enabled [:wake]
          :post {:phase :idle :circuit :half :attempts 2 :max 3 :fails 2 :wait 0 :lease 2 :error "e"}}
         {:id :job-runner/success-closes-the-circuit :quint-domain? true
          :pre {:phase :running :circuit :half :attempts 3 :max 3 :fails 2 :wait 0 :lease 3 :error "e"}
          :input {:type :result :lease 3 :ok? true :fatal? false} :enabled [:succeed]
          :post {:phase :succeeded :circuit :closed :attempts 3 :max 3 :fails 0 :wait 0 :lease 3}}
         {:id :job-runner/finished-cannot-cancel :quint-domain? true
          :pre {:phase :succeeded :circuit :closed :attempts 1 :max 3 :fails 0 :wait 0 :lease 1}
          :input {:type :cancel} :enabled [] :raises "no action accepts input cancel"}]}

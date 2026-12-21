;; Outputs a host must observe, written from the intended protocol: what the
;; host does next, once, in order. Fields read the state before the step.
(local CAP "tool-call loop exceeded safety cap")
{:category :outputs
 :machine :examples/turn-requests/machine.fnl
 :cases [{:id :outputs/execute-runs-tools
          :quint-domain? true
          :pre {:phase :request :remaining 2 :disabled? false :refusals 0}
          :input {:type :reply :stop :tool-use :calls? true :steered? false}
          :enabled [:reply-execute]
          :post {:phase :execute :remaining 1 :disabled? false :refusals 0}
          :outputs [{:type :run-tools}]}
         {:id :outputs/refusal-reports-new-count
          :quint-domain? true
          :pre {:phase :request :remaining 2 :disabled? true :refusals 1}
          :input {:type :reply :stop :tool-use :calls? true :steered? false}
          :enabled [:reply-refuse]
          :post {:phase :refuse :remaining 1 :disabled? true :refusals 2}
          :outputs [{:type :refuse-tools :count 2}]}
         {:id :outputs/poll-asks-for-input
          :quint-domain? true
          :pre {:phase :request :remaining 1 :disabled? false :refusals 0}
          :input {:type :reply :stop :stop :calls? false :steered? false}
          :enabled [:reply-poll]
          :post {:phase :poll :remaining 0 :disabled? false :refusals 0}
          :outputs [{:type :poll-input}]}
         {:id :outputs/error-notifies-then-finishes
          :quint-domain? true
          :pre {:phase :request :remaining 1 :disabled? false :refusals 0}
          :input {:type :reply :stop :error :calls? false :steered? false :error "probe"}
          :enabled [:reply-error]
          :post {:phase :failed :remaining 1 :disabled? false :refusals 0 :error "probe"}
          :outputs [{:type :notify :message "probe"} {:type :finish :error "probe"}]}
         {:id :outputs/done-finishes-without-error
          :quint-domain? true
          :pre {:phase :poll :remaining 1 :disabled? false :refusals 0}
          :input {:type :polled :injected? false}
          :enabled [:poll-done]
          :post {:phase :done :remaining 1 :disabled? false :refusals 0}
          :outputs [{:type :finish}]}
         {:id :outputs/cap-notifies-then-finishes
          :quint-domain? true
          :pre {:phase :execute :remaining 0 :disabled? false :refusals 0}
          :input {:type :settled}
          :enabled [:execute-cap]
          :post {:phase :failed :remaining 0 :disabled? false :refusals 0 :cap? true :error CAP}
          :outputs [{:type :notify :message CAP} {:type :finish :error CAP}]}
         {:id :outputs/continue-requests-a-reply
          :quint-domain? true
          :pre {:phase :execute :remaining 2 :disabled? false :refusals 0}
          :input {:type :settled}
          :enabled [:execute-continue]
          :post {:phase :request :remaining 2 :disabled? false :refusals 0}
          :outputs [{:type :request-reply :remaining 2}]}
         {:id :outputs/disabled-emits-nothing
          :quint-domain? true
          :pre {:phase :done :remaining 1 :disabled? false :refusals 0}
          :input {:type :settled}
          :enabled []
          :raises "no action accepts input settled"}]}

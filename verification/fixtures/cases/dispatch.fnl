;; Handwritten results for constant products, first, count and conditional outputs.
{:category :dispatch
 :machine :verification/fixtures/dispatch/machine.fnl
 :cases [{:id :dispatch/initial :quint-domain? true :init []
          :post {:busy1 false :busy2 false :spent 0}}
         {:id :dispatch/first-free-worker :quint-domain? true
          :pre {:busy1 true :busy2 false :spent 3} :input {:type :assign :cost 1} :enabled [:assign]
          :post {:busy1 true :busy2 true :spent 7}
          :outputs [{:type :start :worker 2} {:type :load :busy1 true :busy2 true}]}
         {:id :dispatch/over-budget :quint-domain? true
          :pre {:busy1 false :busy2 false :spent 3} :input {:type :assign :cost 2} :enabled [:refuse]
          :post {:busy1 false :busy2 false :spent 3} :outputs []}
         {:id :dispatch/full :quint-domain? true
          :pre {:busy1 true :busy2 true :spent 7} :input {:type :assign :cost 1} :enabled [:full]
          :post {:busy1 true :busy2 true :spent 7} :outputs []}
         {:id :dispatch/only-busy-workers-stop :quint-domain? true
          :pre {:busy1 false :busy2 true :spent 7} :input {:type :free :done1 true :done2 true} :enabled [:free]
          :post {:busy1 false :busy2 false :spent 7} :outputs [{:type :stopped :worker 2}]}
         {:id :dispatch/both-stop-in-order :quint-domain? true
          :pre {:busy1 true :busy2 true :spent 7} :input {:type :free :done1 true :done2 true} :enabled [:free]
          :post {:busy1 false :busy2 false :spent 7}
          :outputs [{:type :stopped :worker 1} {:type :stopped :worker 2}]}]}

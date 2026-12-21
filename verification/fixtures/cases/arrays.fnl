;; Array elements appear to the caller as scalar fields.
{:category :arrays
 :machine :verification/fixtures/token-ring/machine.fnl
 :cases [{:id :arrays/initial :quint-domain? true :init []
          :post {:held1 true :held2 false :held3 false :seat 1 :passes1 0 :passes2 0 :passes3 0}}
         {:id :arrays/pass-writes-two-elements :quint-domain? true
          :pre {:held1 false :held2 true :held3 false :seat 2 :passes1 1 :passes2 0 :passes3 0}
          :input {:type :pass :to 3} :enabled [:pass]
          :post {:held1 false :held2 false :held3 true :seat 3 :passes1 1 :passes2 1 :passes3 0}}
         {:id :arrays/outside-reads-the-fallback :quint-domain? true
          :pre {:held1 true :held2 false :held3 false :seat 1 :passes1 0 :passes2 0 :passes3 0}
          :input {:type :pass :to 4} :enabled []
          :raises "no action accepts input pass"}]}

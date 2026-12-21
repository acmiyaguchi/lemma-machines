;; Handwritten results for queues, records and arrays indexed by name.
(local two [{:seq 1 :note 5} {:seq 2}])
(fn state [waiting recent seq note next local? remote?]
  {: waiting : recent :last-seq seq :last-note note : next :open-local local? :open-remote remote?})
{:category :queues
 :machine :verification/fixtures/queues/machine.fnl
 :cases [{:id :queues/initial :quint-domain? true :init [] :post (state [] [] 0 nil 1 true false)}
         {:id :queues/offer-goes-last :quint-domain? true
          :pre (state [{:seq 1 :note 5}] [] 0 nil 2 true false) :input {:type :offer :from :local}
          :enabled [:offer] :post (state two [] 0 nil 3 true false) :outputs []}
         {:id :queues/closed-source :quint-domain? true
          :pre (state [] [] 0 nil 1 true false) :input {:type :offer :from :remote}
          :enabled [:refuse] :post (state [] [] 0 nil 1 true false)
          :outputs [{:type :refused :from :remote}]}
         {:id :queues/take-first-keeps-the-rest :quint-domain? true
          :pre (state two [] 0 nil 3 true false) :input {:type :take :seq 1}
          :enabled [:take] :post (state [{:seq 2}] [1] 1 5 3 true false)
          :outputs [{:type :taken :line-seq 1 :line-note 5 :left [{:seq 2}]}]}
         {:id :queues/take-from-the-middle :quint-domain? true
          :pre (state two [3] 3 nil 3 true false) :input {:type :take :seq 2}
          :enabled [:take] :post (state [{:seq 1 :note 5}] [2] 2 nil 3 true false)
          :outputs [{:type :taken :line-seq 2 :left [{:seq 1 :note 5}]}]}
         {:id :queues/take-missing :quint-domain? true
          :pre (state two [] 0 nil 3 true false) :input {:type :take :seq 4}
          :enabled [:missing] :post (state two [] 0 nil 3 true false) :outputs []}
         {:id :queues/longer-than-any-check
          :pre (state [{:seq 1} {:seq 2} {:seq 3} {:seq 4} {:seq 5}] [1 2 3] 0 nil 3 true false)
          :input {:type :take :seq 4} :quint-domain? false
          :why "Five lines: production has no limit, and only the checks do."
          :enabled [:take]
          :post (state [{:seq 1} {:seq 2} {:seq 3} {:seq 5}] [2 3 4] 4 nil 3 true false)
          :outputs [{:type :taken :line-seq 4 :left [{:seq 1} {:seq 2} {:seq 3} {:seq 5}]}]}
         {:id :queues/switch-one-name :quint-domain? true
          :pre (state [] [] 0 nil 1 true false) :input {:type :switch :from :remote}
          :enabled [:switch] :post (state [] [] 0 nil 1 true true) :outputs []}]}

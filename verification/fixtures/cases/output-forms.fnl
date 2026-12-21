;; Output lists on a small machine: order, repeats, absence and no emission.
(local TREE "(defmachine quiet (state {:n int :on bool}) (input :go {:v (option bool)})
  (output :moved {:from int :flag (option bool)})
  (init [] {:n 0 :on false})
  (action move :go (some? input.v) {:n (+ state.n 1)}
    (emit :moved {:from state.n :flag input.v}) (emit :moved {:from (+ state.n 1)}))
  (action rest :go (not (some? input.v)) {}))")
{:category :outputs
 :cases [{:id :outputs/repeated-kind-keeps-order-and-present-false
          :source TREE
          :quint-domain? false :why "inline source"
          :pre {:n 4 :on true}
          :input {:type :go :v false}
          :enabled [:move]
          :post {:n 5 :on true}
          :outputs [{:type :moved :from 4 :flag false} {:type :moved :from 5}]}
         {:id :outputs/action-without-emit
          :source TREE
          :quint-domain? false :why "inline source"
          :pre {:n 4 :on true}
          :input {:type :go}
          :enabled [:rest]
          :post {:n 4 :on true}
          :outputs []}]}

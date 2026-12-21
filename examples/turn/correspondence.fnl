;; Independent expectations and controls for turn relation comparisons.
{:counts {:tuples 9 :initials 6 :states 53 :queries 2279 :disabled 1935 :edges 344}
 :separate-queries? false
 :controls [{:direction :missing :input {:type :reply :stop :stop :calls? false :steered? false}
             :action :reply-poll :post {:phase :poll :remaining 0 :disabled? false :refusals 0}}
            {:direction :extra :input {:type :settled} :action :none :post :start}]}

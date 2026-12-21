;; Independent expectations and controls for counter relation comparisons.
{:counts {:tuples 3 :initials 3 :states 21 :queries 168 :disabled 117 :edges 51}
 :separate-queries? true
 :controls [{:direction :missing :input {:type :add :by 1}
             :action :add-to-limit :post {:count 1 :limit 1 :mode :stopped :note :limit}}
            {:direction :extra :input {:type :add :by 0} :action :none :post :start}]}

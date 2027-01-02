;; Two tasks and one or two slots suffice to exercise rounds, cancellation and settlement.
{:params {:n [2] :cap [1 2]}
 :state {:n [1 2] :cap [1 2] :next [1 3] :active [0 2] :completed [0 2] :last [0 2] :cursor [0 3]}
 :input {:index [1 2]}
 :steps 10}

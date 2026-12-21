;; Two waiting calls and the first three numbers. Real queues have no limit, so
;; a run may leave these bounds and is then not followed.
{:stop-outside true
 :state {:waiting {:length [0 2] :id [1 3]} :credit [0 2] :next [1 4]}
 :input {:id [0 4] :ticks [0 1]}
 :steps 5}

;; Admit a resume excluded by the runtime ordering assumption.
{:counts {:tuples 2 :initials 2 :states 494 :queries 9880 :disabled 9231 :edges 649}
 :source "policy.fnl" :domain "correspondence-domain.fnl"
 :controls []
 :assumption-control
 {:from "(= input.index (first [i 1 size] (and (> i state.cursor) (= (at state.task i) :running)) 0))"
  :to "(or (= input.index 2) (= input.index (first [i 1 size] (and (> i state.cursor) (= (at state.task i) :running)) 0)))"
  :params-index 2
  :prefix [{:type :launched :outcome :suspended}
           {:type :launched :outcome :suspended}]
  :input {:type :resumed :index 2 :outcome :ok}}}

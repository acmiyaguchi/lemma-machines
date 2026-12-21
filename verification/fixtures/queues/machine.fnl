;; Records, queues and arrays indexed by name, for every backend. Lines wait in
;; order, can be taken out of the middle, and the last taken number is kept.
(import-macros {: defmachine} :lemma-machines.macros)
(defmachine queues
  (record line {:seq int :note (option int)})
  (state {:waiting (queue line) :recent (queue int) :last line :next int
          :open (set-of :local :remote)})
  (input :offer {:from (enum :local :remote) :note (option int)})
  (input :take {:seq int})
  (input :switch {:from (enum :local :remote)})
  (output :taken {:line line :left (queue line)})
  (output :refused {:from (enum :local :remote)})
  (init [] {:waiting [] :recent [] :last {:seq 0} :next 1 :open {:local true :remote false}})
  (defn waits? [q (queue line) seq int] (> (find [x q] (= x.seq seq)) 0))
  ;; The queue has no limit of its own. This policy accepts two lines.
  (on :offer (< state.next 4)
    (choose
      (or (not (at state.open input.from)) (>= (length state.waiting) 2))
      (action refuse {} (emit :refused {:from input.from}))
      :else
      (action offer {:waiting (push state.waiting {:seq state.next :note input.note})
                     :next (+ state.next 1)})))
  (on :take true
    (let [i (find [x state.waiting] (= x.seq input.seq))
          line (at state.waiting i {:seq 0})
          left (remove state.waiting i)]
      (choose
        (= i 0) (action missing {})
        :else (action take {:waiting left :last line
                            :recent (push (remove state.recent 1) line.seq)}
                (emit :taken {:line line :left left})))))
  (action switch :switch true
    {:open (put state.open input.from (not (at state.open input.from)))})
  (invariant in-order
    (= 0 (find [x state.waiting]
           (let [head (at state.waiting 1)]
             (or (>= x.seq state.next) (< x.seq (default head.seq 0)))))))
  (invariant taken-lines-leave
    (= 0 (find [seq state.recent] (or (>= seq state.next) (waits? state.waiting seq)))))
  ;; A find inside a find, which reads the item of the outer one.
  (invariant no-duplicates
    (= 0 (find [x state.waiting]
           (let [i (find [y state.waiting] (= y.seq x.seq))]
             (> (find [y (remove state.waiting i)] (= y.seq x.seq)) 0)))))
  (invariant last-is-recent
    (= state.last.seq (default (at state.recent 1) 0))))

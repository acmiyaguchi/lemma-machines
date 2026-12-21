; The policy of policy.fnl. Hy writes None, True and False and has no {: name}.
(defmachine approval
  (const burst 2)
  (record call {:id int :tool (enum :read :shell :write)})
  (state {:allowed (set-of :read :shell :write)
          :waiting (queue call)
          :credit int :next int})
  (input :request {:tool (enum :read :shell :write)})
  (input :answer {:id int :choice (enum :once :always :deny)})
  (input :elapsed {:ticks int})
  (output :run {:call call})
  (output :ask {:call call})
  (output :refuse {:id int :reason (enum :busy :denied)})
  (init [] {:allowed {:read True :shell False :write False} :waiting [] :credit burst :next 1})

  (on :request True
    (let [call {:id state.next :tool input.tool}
          next (+ state.next 1)]
      (choose
        (not (at state.allowed input.tool))
        (action hold {:next next :waiting (push state.waiting call)} (emit :ask {:call call}))
        (> state.credit 0)
        (action run {:next next :credit (- state.credit 1)} (emit :run {:call call}))
        :else
        (action refuse {:next next} (emit :refuse {:id call.id :reason :busy})))))

  (on :answer True
    (let [i (find [c state.waiting] (= c.id input.id))
          call (at state.waiting i {:id 0 :tool :read})
          waiting (remove state.waiting i)]
      (choose
        (= i 0) (action late {})
        (= input.choice :deny)
        (action deny {:waiting waiting} (emit :refuse {:id call.id :reason :denied}))
        :else
        (action approve
          {:waiting waiting
           :allowed (put state.allowed call.tool
                         (or (at state.allowed call.tool) (= input.choice :always)))}
          (emit :run {:call call})))))

  (action refill :elapsed (> input.ticks 0)
    {:credit (min burst (+ state.credit (* 2 input.ticks)))})

  (invariant credit-in-range (and (>= state.credit 0) (<= state.credit burst)))
  (invariant reading-stays-allowed (at state.allowed :read))
  (invariant ids-are-new
    (= 0 (find [c state.waiting] (or (< c.id 1) (>= c.id state.next)))))
  (invariant ids-wait-once
    (= 0 (find [c state.waiting]
           (let [i (find [d state.waiting] (= d.id c.id))]
             (> (find [d (remove state.waiting i)] (= d.id c.id)) 0))))))

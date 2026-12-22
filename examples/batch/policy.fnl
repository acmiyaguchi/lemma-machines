;; Decisions for one parallel run, over counters only. The application ships
;; what stands above the checking block, which generated code leaves out. The runtime owns the tasks, performs the command
;; named by `phase` and reports what happened as the next input.
;; Modelled on fen.core.batch.machine, which is written by hand.
(import-macros {: defmachine} :lemma-machines.macros)
(defmachine batch
  (state {:phase (enum :launch :resume :yield :cancel :commit)
          :n int :cap int :next int :active int :completed int :last int
          :unwind (option (enum :cancel :error))})
  (input :launched {:outcome (enum :suspended :ok :nil :failed :cancelled)})
  (input :resumed {:index int :outcome (enum :suspended :ok :nil :failed :cancelled)})
  (input :round) (input :yielded)
  (input :unwound {:unwind (enum :cancel :error)})
  (init [n int cap int] (requires (> n 0)) (requires (> cap 0))
    {:phase :launch : n : cap :next 1 :active 0 :completed 0 :last 0})

  ;; A task that ended by itself may extend the committed prefix.
  (defn reach [last int task int outcome str]
    (if (or (= outcome :suspended) (= outcome :cancelled)) last (max last task)))

  (on :launched (= state.phase :launch)
    (let [ended (not= input.outcome :suspended)
          next (+ state.next 1)
          active (if ended state.active (+ state.active 1))
          completed (if ended (+ state.completed 1) state.completed)
          unwind (if (and (= input.outcome :cancelled) (not (some? state.unwind))) :cancel state.unwind)]
      (action launched
        {: next : active : completed : unwind
         :last (reach state.last state.next input.outcome)
         :phase (if (some? unwind) :cancel
                    (and (< active state.cap) (<= next state.n)) :launch
                    (< completed state.n) :resume
                    :commit)})))

  (on :resumed (or (= state.phase :resume) (= state.phase :cancel))
    (action resumed-suspended (= input.outcome :suspended) {})
    (action resumed-ended (not= input.outcome :suspended)
      {:active (- state.active 1) :completed (+ state.completed 1)
       :last (reach state.last input.index input.outcome)
       :unwind (if (and (= input.outcome :cancelled) (not (some? state.unwind))) :cancel state.unwind)}))

  (action round :round (or (= state.phase :resume) (= state.phase :cancel))
    {:phase (if (= state.phase :cancel) :commit
                (some? state.unwind) :cancel
                (= state.completed state.n) :commit
                :yield)})
  (action yielded :yielded (= state.phase :yield)
    {:phase (if (and (< state.active state.cap) (<= state.next state.n)) :launch :resume)})
  (action unwound :unwound (= state.phase :yield) {:phase :cancel :unwind input.unwind})

  ;; One task's result from its own ending and the reason the run unwound.
  (defn settle [task str unwind (option (enum :cancel :error))]
    (if (= task :ok) :result (= task :failed) :failure (= task :nil) :nil-failure
        (= unwind :cancel) :cancelled :interrupted))

  ;; What the runtime promises, what really happened to each task, and the laws.
  (checking
    (const size 3)
    (state {:task (array size (enum :pending :running :abandoned :ok :nil :failed :cancelled))
            :answer (array size (option (enum :result :failure :nil-failure :cancelled :interrupted)))
            :cursor int :done? bool
            :first-unwind (option (enum :cancel :error))})
    (init (requires (<= n size)) {:task :pending :answer nil :cursor 0 :done? false})
    (defn status [outcome (enum :suspended :ok :nil :failed :cancelled) cancelling bool]
      (if (= outcome :suspended) (if cancelling :abandoned :running)
          (= outcome :ok) :ok (= outcome :nil) :nil (= outcome :failed) :failed :cancelled))
    (defn blame [first (option (enum :cancel :error)) outcome str]
      (if (and (= outcome :cancelled) (not (some? first))) :cancel first))

    (track :launched
      {:cursor 0 :task (put state.task state.next (status input.outcome false))
       :first-unwind (blame state.first-unwind input.outcome)})
    ;; One round resumes every running child once, in call order.
    (assume :resumed
      (and (> input.index 0)
           (= input.index (first [i 1 size] (and (> i state.cursor) (= (at state.task i) :running)) 0))))
    (track :resumed
      {:cursor input.index
       :task (put state.task input.index (status input.outcome (= state.phase :cancel)))
       :first-unwind (blame state.first-unwind input.outcome)})
    (assume :round
      (= 0 (first [i 1 size] (and (> i state.cursor) (= (at state.task i) :running)) 0)))
    (track :round {:cursor 0})
    (track :unwound {:first-unwind (if (some? state.first-unwind) state.first-unwind input.unwind)})
    ;; The runtime answers calls 1..last in order, then returns or raises again.
    (input :commit)
    (action commit :commit (and (= state.phase :commit) (not state.done?))
      {:done? true
       :answer (for [i 1 size] (if (<= i state.last) (settle (at state.task i) state.unwind) nil))})

    (defn ended? [task str] (or (= task :ok) (= task :nil) (= task :failed) (= task :cancelled)))
    (defn alive? [task str] (or (= task :running) (= task :abandoned)))
    (invariant cap-respected (<= state.active state.cap))
    (invariant counters-match
      (and (= state.active (count (for [i 1 size] (and (<= i state.n) (alive? (at state.task i))))))
           (= state.completed (count (for [i 1 size] (and (<= i state.n) (ended? (at state.task i))))))))
    (invariant launch-order
      (and (for [i 1 size]
             (or (> i state.n) (= (= (at state.task i) :pending) (>= i state.next))))))
    (invariant unwind-first (= state.unwind state.first-unwind))
    (invariant no-yield-unwound (or (not= state.phase :yield) (not (some? state.unwind))))
    ;; Exactly calls 1..last are answered, so the rest stay open for the caller.
    (invariant answers-a-prefix
      (and (for [i 1 size] (= (some? (at state.answer i)) (and state.done? (<= i state.last))))))
    (invariant answer-is-its-own-ending
      (and (for [i 1 size]
             (or (not (some? (at state.answer i)))
                 (= (at state.answer i)
                    (if (= (at state.task i) :ok) :result
                        (= (at state.task i) :nil) :nil-failure
                        (= (at state.task i) :failed) :failure
                        (= state.unwind :cancel) :cancelled :interrupted))))))
    (invariant keeps-finished
      (and (for [i 1 size]
             (or (not state.done?) (> i state.n) (<= i state.last)
                 (not (or (= (at state.task i) :ok) (= (at state.task i) :nil) (= (at state.task i) :failed)))))))
    (invariant all-on-success (or (not state.done?) (some? state.unwind) (= state.last state.n)))
    (invariant children-settled
      (or (not state.done?) (and (for [i 1 size] (not= (at state.task i) :running)))))))

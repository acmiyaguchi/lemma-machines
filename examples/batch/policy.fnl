;; Decisions for one parallel run, over counters only. This is the module an
;; application would ship. The runtime owns the tasks, performs the command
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
  (action unwound :unwound (= state.phase :yield) {:phase :cancel :unwind input.unwind}))

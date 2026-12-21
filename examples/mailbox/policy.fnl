;; Who holds a session, the lines waiting for it and the jobs that want it.
;; Modelled on fen.core.tasks.machine, which is written by hand.
;; Lines and jobs are numbers here. The runtime keeps their text and callbacks
;; and performs what each output asks for.
(import-macros {: defmachine} :lemma-machines.macros)
(defmachine mailbox
  (record job {:id int :key (option int)})
  (state {:kind (enum :none :turn :exclusive) :n int :hid int :job (option int) :cancel? bool
          :steering (queue int) :follow-up (queue int)
          :start? bool :first-up (option int)
          :jobs (queue job) :next-job int :next-seq int
          :mode (array (enum :steering :follow-up) (enum :one-at-a-time :all))})

  (input :offer {:turn (option int) :follow-up? bool :start-now? bool})
  (input :take {:queue (enum :steering :follow-up)})
  (input :release {:hid (option int)})
  (input :spawn-failed {:hid (option int)})
  (input :cancel {:hid (option int)})
  (input :clear {:lines (enum :steering :follow-up :both)})
  (input :set-mode {:queue (enum :steering :follow-up) :mode (enum :one-at-a-time :all)})
  (input :request-job {:key (option int) :start-now? bool})
  (input :next-job) (input :detach)

  (output :admitted {:seq int :queue (enum :steering :follow-up) :start? bool :consumed? bool})
  (output :refused {:seq int :reason (enum :busy :stale)})
  (output :started {:seq int :turn int :hid int})
  (output :job-started {:job int :hid int})
  (output :requested {:job int :merged? bool})
  (output :released {:ended-turn (option int) :hid int :items (queue int)
                     :cause (enum :exit :spawn-failed)})
  (output :taken {:queue (enum :steering :follow-up) :turn int :items (queue int)})
  (output :cancelled {:accepted? bool :hid int})
  (output :cleared {:turn int :steering (queue int) :follow-up (queue int)})

  (init [] {:kind :none :n 0 :hid 0 :cancel? false :steering [] :follow-up [] :start? false
            :jobs [] :next-job 1 :next-seq 1 :mode :one-at-a-time})

  ;; The line whose offer asked for a turn starts first, else the oldest.
  (defn start-index [q (queue int) first-up (option int)]
    (max 1 (find [seq q] (= first-up seq))))
  (defn rest-of [q (queue int) mode str] (if (= mode :all) [] (remove q 1)))
  (defn taken-of [q (queue int) mode str]
    (if (or (= mode :all) (= (length q) 0)) q (push [] (default (at q 1) 0))))

  (on :offer true
    (let [target (default input.turn -1)
          turn? (= state.kind :turn)
          named? (and (not input.follow-up?) (>= target 0))
          stale? (and named? (> target 0) (not (and turn? (= target state.n))))
          busy? (and named? (= target 0) (not= state.kind :none))
          admit? (not (or stale? busy?))
          steer? (and admit? turn? (not input.follow-up?))
          queue? (and admit? (not steer?))
          asks? (and queue? (not input.follow-up?))
          seq state.next-seq
          waiting (if queue? (push state.follow-up seq) state.follow-up)
          start? (or state.start? asks?)
          first-up (if (and asks? (not (some? state.first-up))) seq state.first-up)
          starts? (and input.start-now? (= state.kind :none) start? (> (length waiting) 0))
          index (start-index waiting first-up)
          line (default (at waiting index) 0)]
      (action offer
        {:next-seq (+ seq 1)
         :steering (if steer? (push state.steering seq) state.steering)
         :follow-up (if starts? (remove waiting index) waiting)
         :start? (and start? (not starts?))
         :first-up (if starts? nil first-up)
         :kind (if starts? :turn state.kind)
         :n (if starts? (+ state.n 1) state.n)
         :hid (if starts? (+ state.hid 1) state.hid)
         :cancel? (and state.cancel? (not starts?))}
        (when stale? (emit :refused {:seq seq :reason :stale}))
        (when busy? (emit :refused {:seq seq :reason :busy}))
        (when steer? (emit :admitted {:seq seq :queue :steering :start? false :consumed? false}))
        (when queue? (emit :admitted {:seq seq :queue :follow-up :start? asks?
                                      :consumed? (and starts? (= line seq))}))
        (when starts? (emit :started {:seq line :turn (+ state.n 1) :hid (+ state.hid 1)})))))

  ;; A pending turn goes before any waiting job.
  (on :next-job true
    (let [idle? (= state.kind :none)
          index (start-index state.follow-up state.first-up)
          job (at state.jobs 1 {:id 0})]
      (choose
        (and idle? state.start? (> (length state.follow-up) 0))
        (action start-turn
          {:follow-up (remove state.follow-up index) :start? false :first-up nil
           :kind :turn :n (+ state.n 1) :hid (+ state.hid 1) :cancel? false}
          (emit :started {:seq (default (at state.follow-up index) 0)
                          :turn (+ state.n 1) :hid (+ state.hid 1)}))
        (and idle? (> (length state.jobs) 0))
        (action start-job
          {:jobs (remove state.jobs 1) :kind :exclusive :job job.id :hid (+ state.hid 1) :cancel? false}
          (emit :job-started {:job job.id :hid (+ state.hid 1)}))
        :else (action wait {}))))

  ;; A request with the key of a waiting job stands for that job.
  (on :request-job true
    (let [same (find [j state.jobs] (and (some? input.key) (= j.key input.key)))
          old (at state.jobs same {:id state.next-job})
          jobs (if (= same 0) (push state.jobs {:id state.next-job :key input.key}) state.jobs)
          head (at jobs 1 {:id 0})
          pending? (and state.start? (> (length state.follow-up) 0))
          starts? (and input.start-now? (= state.kind :none) (not pending?))]
      (action request-job
        {:next-job (if (= same 0) (+ state.next-job 1) state.next-job)
         :jobs (if starts? (remove jobs 1) jobs)
         :kind (if starts? :exclusive state.kind)
         :job (if starts? head.id state.job)
         :hid (if starts? (+ state.hid 1) state.hid)
         :cancel? (and state.cancel? (not starts?))}
        (emit :requested {:job old.id :merged? (> same 0)})
        (when starts? (emit :job-started {:job head.id :hid (+ state.hid 1)})))))

  ;; Only the current holder's number counts, so a late report does nothing.
  (on :release true
    (let [current? (and (not= state.kind :none) (= input.hid state.hid))]
      (choose
        current? (action release {:kind :none :job nil :cancel? false :steering []}
                   (emit :released {:ended-turn (if (= state.kind :turn) state.n nil) :hid state.hid
                                    :items state.steering :cause :exit}))
        :else (action stale-release {}))))
  (on :spawn-failed true
    (let [current? (and (not= state.kind :none) (= input.hid state.hid))]
      (choose
        current? (action spawn-failed {:kind :none :job nil :cancel? false :steering []}
                   (emit :released {:ended-turn (if (= state.kind :turn) state.n nil) :hid state.hid
                                    :items state.steering :cause :spawn-failed}))
        :else (action stale-spawn-failed {}))))

  (on :take true
    (let [mode (at state.mode input.queue)
          allowed? (and (= state.kind :turn)
                        (or (= input.queue :steering) (= (length state.steering) 0)))]
      (action take
        {:steering (if (and allowed? (= input.queue :steering)) (rest-of state.steering mode) state.steering)
         :follow-up (if (and allowed? (= input.queue :follow-up)) (rest-of state.follow-up mode) state.follow-up)}
        (emit :taken {:queue input.queue :turn state.n
                      :items (if (not allowed?) []
                                 (taken-of (if (= input.queue :steering) state.steering state.follow-up) mode))}))))

  (on :cancel true
    (let [current? (and (not= state.kind :none) (= input.hid state.hid))]
      (action cancel {:cancel? (or state.cancel? current?)}
        (emit :cancelled {:accepted? current? :hid state.hid}))))

  (on :clear true
    (let [steering? (not= input.lines :follow-up)
          follow-up? (not= input.lines :steering)]
      (action clear {:steering (if steering? [] state.steering)
                     :follow-up (if follow-up? [] state.follow-up)
                     :start? (and state.start? (not follow-up?))
                     :first-up (if follow-up? nil state.first-up)}
        (emit :cleared {:turn state.n :steering (if steering? state.steering [])
                        :follow-up (if follow-up? state.follow-up [])}))))

  (action set-mode :set-mode true {:mode (put state.mode input.queue input.mode)})
  (action detach :detach true {:start? false :first-up nil})

  (invariant steering-needs-a-turn (or (= state.kind :turn) (= (length state.steering) 0)))
  (invariant only-a-holder-is-cancelled (or (not state.cancel?) (not= state.kind :none)))
  (invariant a-pending-start-has-its-line
    (or (not state.start?) (> (find [seq state.follow-up] (= state.first-up seq)) 0)))
  (invariant lines-wait-once
    (and (= 0 (find [seq state.follow-up] (>= seq state.next-seq)))
         (= 0 (find [seq state.steering]
                (or (>= seq state.next-seq) (> (find [other state.follow-up] (= other seq)) 0))))))
  (invariant job-keys-are-unique
    (= 0 (find [j state.jobs]
           (and (some? j.key)
                (not= j.id (let [i (find [k state.jobs] (= k.key j.key))
                                 first (at state.jobs i)]
                             (default first.id 0))))))))

;; Up to two waiting lines and jobs, two turns and any call. Real queues have
;; no limit, so a run may leave these bounds and is then not followed.
{:stop-outside true
 :state {:n [0 1] :hid [0 2] :job [1 2] :steering {:length [0 2] :item [1 3]}
         :follow-up {:length [0 2] :item [1 3]} :first-up [1 3]
         :jobs {:length [0 2] :id [1 2] :key [1 1]} :next-job [1 3] :next-seq [1 4]}
 :input {:turn [0 1] :hid [0 2] :key [1 1]}
 :steps 4}

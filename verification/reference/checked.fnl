;; Run a machine that has a checking block. The compiled module knows nothing
;; of the block, so M.backend calls it with its own fields and adds the record
;; beside its answer. Comparing that with the reference interpreter on the
;; whole checked machine tests the shipped decisions, not the block itself.
(local interp (require :verification.reference.interpreter))
(local ir (require :lemma-machines.ir))
(local M {})

(fn M.parse [text filename]
  "The machine to check in module `text`, or nil and a diagnostic."
  (let [(m why) (interp.parse text filename)]
    (values (and m (ir.checked m)) why)))

(fn own [fields record]
  (collect [_ f (ipairs fields)] f.name (. record f.name)))

(fn M.shipped-state [m state]
  "What the shipped machine keeps of a checked state."
  (case (ir.additions m)
    {: shipped} (own shipped.state state)
    _ state))

(fn M.backend [m compiled]
  "`compiled`, extended to the checked machine m when it has a block."
  (case (ir.additions m)
    nil compiled
    {: shipped : events : assumes : tracks}
    (let [h (interp.load m)
          kept (collect [_ f (ipairs shipped.state)] f.name true)
          recorded (icollect [_ f (ipairs m.state)] (when (not (. kept f.name)) f))]
      (fn beside [state record]
        (each [_ f (ipairs recorded)] (tset state f.name (. record f.name)))
        state)
      {:name compiled.name
       :prepare compiled.prepare
       :initial (fn [handle args]
                  (let [r (compiled.initial handle args)
                        whole (when r.state (interp.backend.initial h args))]
                    (if (not whole) r
                        ;; The block may promise more about the parameters.
                        whole.raised {:raised whole.raised}
                        (do (beside r.state whole.state) r))))
       :transition
       (fn [handle state input]
         (fn value [e] (interp.eval e {:vars {} :helpers h.helpers : state : input}))
         (if (. events input.type) (interp.backend.transition h state input)
             (and (. assumes input.type) (not (value (. assumes input.type))))
             {:enabled [] :raised (.. m.name ": no action accepts input " input.type)}
             (let [r (compiled.transition handle (own shipped.state state) input)]
               (when r.successor
                 (beside r.successor state)
                 (each [_ f (ipairs (or (. tracks input.type) []))]
                   (tset r.successor f.field (value f.value))))
               r)))})))

(fn M.coverage [m inputs]
  "Count the calls the assumptions of m leave out. An assumption narrows what a
   check covers, so one that excludes every call would pass without evidence.
   Returns an observer for explorer.validate and the counts by input kind."
  (case (ir.additions m)
    {: shipped : assumes}
    (let [h (interp.load shipped)
          counts (collect [_ i (ipairs m.inputs)] i.kind {:offered 0 :excluded 0})]
      (values (fn [state i observation]
                (when state
                  (let [input (. inputs i)
                        n (. counts input.type)]
                    (if (< 0 (length observation.enabled)) (set n.offered (+ n.offered 1))
                        (and (. assumes input.type)
                             (interp.select h (own shipped.state state) input))
                        (set n.excluded (+ n.excluded 1))))))
              counts))))

M

;; Capture and independently replay traces from finite example searches.
(local wire (require :lemma-machines.wire))
(local explorer (require :verification.exploration.explorer))
(local M {})

(fn M.verify-trace [machine trace]
  ;; Reconstruct the path from the v1 data alone before asking the M0
  ;; runner to replay it. This also works on a saved execution.
  (let [data (wire.read :trace trace)
        choices (collect [i input (ipairs machine.d.inputs)] input.type i)
        path (icollect [_ e (ipairs data.events)]
               {:choice (if e.init 1 (assert (. choices e.input) e.input))
                :state (wire.unpack-slots machine.m.state e.post)})]
    (assert (= data.machine machine.m.name) "wrong machine")
    (assert (= trace (explorer.replay machine.src machine.m machine.d path)) "trace differs after replay")
    path))

(fn M.capture [machine node]
  (assert node "missing witness")
  (let [events []
        m machine.m
        d machine.d]
    (var cursor node)
    (while cursor
      (let [event (if cursor.prev
                      (let [pre cursor.prev.state
                            input (. d.inputs cursor.choice)
                            names (machine.api.enabled pre input)]
                        {:pre (wire.slots m.state pre) :input input.type :args []
                         :enabled names :action (. names 1)})
                      {:init []})]
        (set event.post (wire.slots m.state cursor.state))
        (when (and m.outputs cursor.prev)
          (let [(_ _ outputs) (machine.api.step-with-action cursor.prev.state
                                                            (. d.inputs cursor.choice))]
            (set event.outputs (wire.output-slots m outputs))))
        (table.insert events 1 event)
        (set cursor cursor.prev)))
    (values (wire.write :trace {:machine m.name : events}) events)))

(fn M.replay [machine node]
  (let [(trace events) (M.capture machine node)
        path (M.verify-trace machine trace)]
    (when (os.getenv :SHOW_TRACE) (print trace))
    (print (.. "replayed " node.depth " steps: "
               (table.concat (fcollect [i 2 (length events)] (. events i :input)) " ")))
    (values path trace)))

M

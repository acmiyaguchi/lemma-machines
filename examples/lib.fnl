;; Finite families of ordinary defmachine declarations. Use the compiled step
;; for exhaustive search and replay selected actual paths on both backends.
(local fennel (require :fennel))
(local interp (require :verification.reference.interpreter))
(local runner (require :verification.fixtures.runner))
(local domain (require :verification.domains.domain))
(local wire (require :lemma-machines.wire))
(local explorer (require :verification.exploration.explorer))
(local M {})

(fn M.machine [name]
  (let [body []
        fields []
        initial []
        bounds {:state {} :input {}}
        inputs {}]
    (fn emit [fmt ...] (table.insert body (string.format fmt ...)))
    (fn field [k value lo hi]
      (assert (not (. bounds.state k)) k)
      (tset bounds.state k [lo hi])
      (table.insert fields (.. ":" k " int"))
      (table.insert initial (.. ":" k " " value)))
    (fn action [tag guard updates]
      (assert (not (. inputs tag)) tag)
      (tset inputs tag true)
      (emit "(input :%s {})" tag)
      (emit "(action do-%s :%s %s {%s})" tag tag guard updates))
    (fn build []
      (let [text (table.concat ["(import-macros {: defmachine} :lemma-machines.macros)"
                                (.. "(defmachine " name)
                                (.. "(state {" (table.concat fields " ") "})")
                                (.. "(init [] {" (table.concat initial " ") "})")
                                (table.concat body "\n") ")"] "\n")
            filename (.. name ".fnl")
            m (assert (interp.parse text filename))
            d (domain.build m bounds)]
        (when (os.getenv :SHOW_SOURCE) (print text (runner.view bounds)))
        {:src {: text : filename} : m : d :api (fennel.eval text {: filename})}))
    {: emit : field : action : build : bounds}))

(fn M.key [s fields]
  (string.char (table.unpack (icollect [_ f (ipairs fields)] (. s f.name)))))

(fn M.transitions [machine s visit]
  (each [i input (ipairs machine.d.inputs)]
    (let [enabled (machine.api.enabled s input)]
      (when (> (length enabled) 0)
        (assert (= 1 (length enabled)) "overlap")
        (let [next (machine.api.step s input)]
          (assert (machine.d.contains? next) "domain escape")
          (visit next i))))))

(fn M.search [machine observe ?key ?edge]
  (let [key (or ?key M.key)
        fields machine.m.state
        root {:state (machine.api.initial) :choice 1 :depth 0}
        queue [root]
        seen {(key root.state fields) true}]
    (assert (machine.d.contains? root.state))
    (var hit nil)
    (each [_ node (ipairs queue) &until hit]
      (if (observe node.state node) (set hit node)
          (M.transitions machine node.state
            (fn [s i]
              (when ?edge (?edge node.state s i))
              (let [k (key s fields)]
                (when (not (. seen k))
                  (tset seen k true)
                  (table.insert queue {:state s :choice i :prev node :depth (+ 1 node.depth)})))))))
    (values (length queue) hit)))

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

(fn M.size [items] (accumulate [n 0 _ (pairs items)] (+ n 1)))

(fn M.compare [name actual]
  (when (os.getenv :LEMMA_REF_WORK)
    (let [expected {}]
      (each [line (io.lines (.. (os.getenv :LEMMA_REF_WORK) "/" name ".data"))]
        (tset expected (assert (tonumber line) line) true))
      (assert (> (M.size expected) 0))
      (assert (not (runner.first-difference name expected actual))
              (.. name " disagrees with TLC"))
      (print (.. name " matched " (M.size expected) " distinct TLC observations")))))

M

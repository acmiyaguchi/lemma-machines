;; Exhaustive breadth-first search of a finite machine. Validation optionally checks compiled
;; code at every query. Each discovered state retains one shortest incoming edge.
(local checked (require :verification.reference.checked))
(local interp (require :verification.reference.interpreter))
(local runner (require :verification.fixtures.runner))
(local diff (require :verification.replay.differential))
(local wire (require :lemma-machines.wire))
(local M {})

(fn M.bad-invariant [h s ?target]
  (accumulate [bad nil _ inv (ipairs h.ir.invariants) &until bad]
    (when (and (or (not ?target) (= ?target inv.name))
               (not (interp.eval inv.expr {:state s :helpers h.helpers})))
      inv.name)))

(fn M.search [m domain ?limit ?target ?check]
  (let [h (interp.load m)
        seen {}
        queue []
        result {:states 0 :initials 0 :disabled 0 :terminals 0 :edges 0
                :complete? false}]
    (when ?check
      (set result.tuples 0)
      (set result.queries 0))
    (fn fail [kind node ?name]
      (let [path []]
        (var cursor node)
        (while cursor
          (table.insert path 1 {:choice cursor.choice :state cursor.state})
          (set cursor cursor.prev))
        (set result.failure kind)
        (set result.name ?name)
        (set result.path path)))
    (fn compare [node i mismatch observation]
      (if mismatch
          (do (fail :translation node)
              (set result.query i)
              (set result.mismatch mismatch))
          (do
            (when ?check.observe (?check.observe (?. node :state) i observation))
            observation)))
    (fn discover [s choice ?prev]
      (let [key (wire.write :trace (wire.slots m.state s))]
        (when (not (. seen key))
          (let [node {:state s : choice :prev ?prev}
                bad (M.bad-invariant h s ?target)]
            (if bad (fail :invariant node bad)
                (not (domain.contains? s))
                (if domain.open (set result.outside (+ 1 (or result.outside 0)))
                    (fail :escape node))
                (and ?limit (>= result.states ?limit)) (fail :limit node)
                (do
                  (tset seen key true)
                  (table.insert queue node)
                  (set result.states (+ result.states 1))))))))
    (each [i args (ipairs domain.params) &until result.failure]
      (let [r (if ?check
                  (do (set result.tuples (+ result.tuples 1))
                      (compare nil i (diff.initial ?check.backend h ?check.handle args)))
                  (interp.backend.initial h args))]
        (when r
          (assert (not r.malformed) r.malformed)
          (if r.state (discover r.state i)
              (assert (= :requirement (diff.failure r.raised)) r.raised)))))
    (set result.initials result.states)
    (each [_ node (ipairs queue) &until result.failure]
      (var terminal true)
      (each [i input (ipairs domain.inputs) &until result.failure]
        (let [r (when ?check
                  (set result.queries (+ result.queries 1))
                  (compare node i (diff.transition ?check.backend h ?check.handle node.state input)))]
          (when (not result.failure)
            (let [names (if r (assert r.enabled r.enabled-raised)
                            (interp.enabled h node.state input))]
              (if (= 0 (length names)) (set result.disabled (+ result.disabled 1))
                  (do
                    (set terminal false)
                    (set result.edges (+ result.edges 1))
                    (let [s (if r (assert r.successor r.raised)
                                (interp.step h node.state input))]
                      (if (and (not ?target) (> (length names) 1))
                          (fail :overlap {:state s :choice i :prev node})
                          (discover s i node)))))))))
      (when (and terminal (not result.failure))
        (set result.terminals (+ result.terminals 1))))
    (set result.complete? (and (not result.failure) (> result.initials 0)))
    result))

(fn M.validate [src m domain ?backend ?observe ?limit]
  (let [backend (checked.backend m (or ?backend runner.backends.compiled))
        prepared (backend.prepare src)]
    (M.search m domain ?limit nil
              {: backend :handle (assert prepared.machine prepared.diagnostic)
               :observe ?observe})))

;; Both TLC and native paths use a one-based parameter choice at the root
;; and a one-based input choice thereafter. Assert each observed snapshot.
(fn M.replay [src m domain path]
  (let [h (interp.load m)
        compiled (checked.backend m runner.backends.compiled)
        handle (assert (. (compiled.prepare src) :machine))
        events []]
    ;; Induction roots are arbitrary invariant states, not initializations.
    (assert (> (length path) 0) "empty witness")
    (var pre (when (= 0 (. path 1 :choice)) (. path 1 :state)))
    (for [i (if pre 2 1) (length path)]
      (let [node (. path i)
            choice (assert (. (if pre domain.inputs domain.params) node.choice))
            (a b) (if pre
                      (values (interp.backend.transition h pre choice)
                              (compiled.transition handle pre choice))
                      (values (interp.backend.initial h choice)
                              (compiled.initial handle choice)))
            delta (if pre (diff.compare-transition a b) (diff.compare-initial a b))
            post (or a.successor a.state)
            fields (when pre
                     (accumulate [fs nil _ v (ipairs m.inputs)]
                       (if (= v.kind choice.type) v.fields fs)))]
        (assert (not delta) (runner.view delta))
        (assert (and post (not (runner.first-difference :state node.state post)))
                (.. "replay disagrees at state " i))
        (let [event (if pre
                        {:pre (wire.slots m.state pre) :input choice.type
                         :args (wire.slots fields choice) :enabled a.enabled :action a.action}
                        {:init (wire.slots m.params
                                 (collect [k p (ipairs m.params)] p.name (. choice k)))})]
          (set event.post (wire.slots m.state post))
          (when a.outputs (set event.outputs (wire.output-slots m a.outputs)))
          (table.insert events event))
        (set pre post)))
    (wire.write :trace {:machine m.name : events})))

M

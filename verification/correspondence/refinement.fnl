;; Finite safety refinement at completed calls. Direct validation compares all
;; decisions. Projection allows hidden steps and checks visible inclusion only.
;; A hidden step must emit nothing the output mapping keeps.
(local fennel (require :fennel))
(local checked (require :verification.reference.checked))
(local interp (require :verification.reference.interpreter))
(local runner (require :verification.fixtures.runner))
(local domain (require :verification.domains.domain))
(local explorer (require :verification.exploration.explorer))
(local graph (require :verification.spec.graph))
(local wire (require :lemma-machines.wire))
(local M {})

(fn M.direct [src bounds]
  (let [m (assert (checked.parse src.text src.filename))]
    (explorer.validate src m (domain.build m bounds))))

;; Always use the unrestricted finite relation. An abstract environment that
;; filters behaviors would require a separate argument for its assumptions.
(fn M.relation [src bounds]
  (let [m (assert (checked.parse src.text src.filename))]
    (graph.build src m {:name m.name :domain (domain.build m bounds) :exclude {}})))

(fn key [record] (wire.write :trace record))

(fn M.project [concrete abstract project label ?outputs]
  (assert (and (> (length concrete.roots) 0) (> (length abstract.roots) 0))
          "refinement requires nonempty root sets")
  (let [roots {} states {}
        counts {:roots (length concrete.roots) :visible 0 :hidden 0}
        projected (icollect [_ node (ipairs concrete.nodes)]
                    (key (project node.path.state)))]
    (each [v node (ipairs abstract.nodes)]
      (tset states (key node.path.state) v))
    (each [_ v (ipairs abstract.roots)]
      (tset roots (key (. abstract.nodes v :path :state)) true))
    (fn failure [kind v ?edge]
      (let [path []]
        (var cursor (. concrete.nodes v :path))
        (while cursor
          (table.insert path 1 {:state cursor.state :choice cursor.choice})
          (set cursor cursor.prev))
        (when ?edge
          (table.insert path {:state (. concrete.nodes ?edge.to :path :state) :choice ?edge.choice}))
        (set counts.failure kind)
        (set counts.trace (explorer.replay concrete.src concrete.m concrete.env.domain path))))
    (each [_ v (ipairs concrete.roots) &until counts.failure]
      (when (not (. roots (. projected v))) (failure :root v)))
    (each [v node (ipairs concrete.nodes) &until counts.failure]
      (let [pre (. projected v)
            source (. states pre)]
        (when (not source) (failure :state v))
        (each [_ edge (ipairs node.edges) &until counts.failure]
          (let [input (. concrete.env.domain.inputs edge.choice)
                (mapped action) (label input edge.action)
                post (. projected edge.to)
                emitted (or edge.outputs [])
                shown (key (if ?outputs (?outputs emitted) emitted))]
            (if (= mapped :internal)
                (do
                  (set counts.hidden (+ 1 counts.hidden))
                  (if (not= pre post) (failure :stutter v edge)
                      (not= shown (key [])) (failure :hidden-output v edge)))
                (let [expected (key (assert mapped "missing input projection"))
                      matching (accumulate [found nil _ e (ipairs (. abstract.nodes source :edges)) &until found]
                              (when (and (= action e.action)
                                         (= expected (key (. abstract.env.domain.inputs e.choice))))
                                e))]
                  (set counts.visible (+ 1 counts.visible))
                  (if (not matching) (failure :label v edge)
                      (not= post (key (. abstract.nodes matching.to :path :state)))
                      (failure :successor v edge)
                      (not= shown (key (or matching.outputs [])))
                      (failure :outputs v edge))))))))
    counts))

(fn M.embed [system policy-src spec]
  "Replay every root and edge of the finite graph `system` against a policy,
   on both its compiled Lua and the reference interpreter. The policy alone may
   have no finite graph, since only the system says how it is called."
  (let [m (assert (interp.parse policy-src.text policy-src.filename))
        h (interp.load m)
        api (fennel.eval policy-src.text {:filename policy-src.filename})
        counts {:roots (length system.roots) :visible 0 :hidden 0}
        domain system.env.domain]
    (assert (< 0 counts.roots) "refinement requires a nonempty root set")
    (fn failure [message v ?edge]
      (let [path []]
        (var cursor (. system.nodes v :path))
        (while cursor
          (table.insert path 1 {:state cursor.state :choice cursor.choice})
          (set cursor cursor.prev))
        (when ?edge
          (table.insert path {:state (. system.nodes ?edge.to :path :state) :choice ?edge.choice}))
        (set counts.failure message)
        (set counts.trace (explorer.replay system.src system.m domain path))))
    (fn differs [want ok got]
      (if (not ok) (.. "the policy raised: " (tostring got))
          (let [(path x y) (runner.first-difference :state want got)]
            (when path (.. path " is " (fennel.view x) " in the system and " (fennel.view y)
                           " in the policy")))))
    (each [_ v (ipairs system.roots) &until counts.failure]
      (let [node (. system.nodes v :path)
            params (. domain.params node.choice)
            args (if spec.initial (spec.initial params) params)
            want (spec.state node.state)]
        (each [_ message (ipairs [(or (differs want (pcall interp.initial h args)) false)
                                  (or (differs want (pcall api.initial (table.unpack args 1 (length m.params)))) false)])]
          (when (and message (not counts.failure)) (failure (.. "initial " message) v)))))
    (each [v node (ipairs system.nodes) &until counts.failure]
      (each [_ edge (ipairs node.edges) &until counts.failure]
        (let [before node.path.state
              after (. system.nodes edge.to :path :state)
              call (spec.call (. domain.inputs edge.choice) before after)
              pre (spec.state before)
              post (spec.state after)
              emitted (or edge.outputs [])
              shown (if spec.outputs (spec.outputs emitted) m.outputs emitted [])]
          (if (= nil call)
              (do (set counts.hidden (+ counts.hidden 1))
                  (case (differs pre true post)
                    message (failure (.. "a step without a call changes " message) v edge))
                  (when (and (not counts.failure) (< 0 (length shown)))
                    (failure "a step without a call emits policy outputs" v edge)))
              (do (set counts.visible (+ counts.visible 1))
                  (each [_ step (ipairs [#(interp.step h pre call) #(api.step-with-action pre call)])]
                    (when (not counts.failure)
                      (let [(ok got _ outputs) (pcall step)]
                        (case (differs post ok got)
                          message (failure (.. "after " call.type ", " message) v edge)
                          _ (let [path (runner.first-difference :outputs shown (or outputs []))]
                              (when path
                                (failure (.. "after " call.type ", " path " differs") v edge)))))))
                  (when (and (not counts.failure) (not= 1 (length (interp.enabled h pre call))))
                    (failure (.. "overlapping policy actions for " call.type) v edge)))))))
    counts))

M

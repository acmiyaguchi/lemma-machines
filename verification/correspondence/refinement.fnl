;; Finite safety refinement at completed calls. Direct validation compares all
;; decisions. Projection allows hidden steps and checks visible inclusion only.
;; A hidden step must emit nothing the output mapping keeps.
(local interp (require :verification.reference.interpreter))
(local domain (require :verification.domains.domain))
(local explorer (require :verification.exploration.explorer))
(local graph (require :verification.spec.graph))
(local wire (require :lemma-machines.wire))
(local M {})

(fn M.direct [src bounds]
  (let [m (assert (interp.parse src.text src.filename))]
    (explorer.validate src m (domain.build m bounds))))

;; Always use the unrestricted finite relation. An abstract environment that
;; filters behaviors would require a separate argument for its assumptions.
(fn M.relation [src bounds]
  (let [m (assert (interp.parse src.text src.filename))]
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

M

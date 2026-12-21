;; Finite progress specifications for the nullary, byte-keyed example machines.
;; Every reachable snapshot can start the suffix after excluded events cease.
(local search (require :verification.exploration.search))
(local M {})

(fn M.graph [machine spec]
  (assert (or (= spec.fairness :strong) (= spec.fairness :none)) "expected strong or none")
  (assert (= 0 (length machine.m.params)) "progress expects nullary initialization")
  (each [_ variant (ipairs machine.m.inputs)]
    (assert (= 0 (length variant.fields)) (.. "expected nullary input " variant.kind)))
  (let [ids {}
        roots []
        nodes []
        excluded {}
        known {}
        order spec.scheduler]
    (each [_ input (ipairs machine.d.inputs)]
      (assert (not (. known input.type)) (.. "multiple inputs for " input.type))
      (tset known input.type true))
    (fn claim [tag]
      (assert (. known tag) (.. "unknown or repeated input " tag))
      (tset known tag nil))
    (each [_ tag (ipairs spec.exclude)]
      (claim tag)
      (tset excluded tag true))
    (when order
      (each [_ tags (ipairs [order.drain order.round-robin])]
        (each [_ tag (ipairs tags)] (claim tag)))
      (assert (not (next known)) (.. "unscheduled input " (tostring (next known)))))
    (fn intern [path cursor]
      (let [key (.. cursor "/" (search.key path.state machine.m.state))]
        (when (not (. ids key))
          (let [goal (spec.eventually-always path.state)]
            (assert (= :boolean (type goal)) "expected boolean goal")
            (table.insert nodes {: path : cursor : goal :edges []})
            (tset ids key (length nodes))))
        (. ids key)))
    (search.search machine (fn [_ path] (table.insert roots (intern path 1)) false))
    ;; The queue grows as the scheduler discovers new (snapshot, cursor) pairs.
    (each [_ node (ipairs nodes)]
      (local enabled {})
      (fn add [tag cursor]
        (let [path (. enabled tag)]
          (table.insert node.edges {: tag :to (intern path cursor)})))
      (search.transitions machine node.path.state
        (fn [state choice]
          (let [tag (. machine.d.inputs choice :type)]
            (when (not (. excluded tag))
              (tset enabled tag {: state : choice :prev node.path :depth (+ node.path.depth 1)})
              (when (not order) (add tag 1))))))
      (when order
        (each [_ tag (ipairs order.drain) &until (> (length node.edges) 0)]
          (when (. enabled tag) (add tag node.cursor)))
        (let [n (length order.round-robin)]
          (for [offset 0 (- n 1) &until (> (length node.edges) 0)]
            (let [index (+ 1 (% (+ (- node.cursor 1) offset) n))
                  tag (. order.round-robin index)]
              (when (. enabled tag) (add tag (+ 1 (% index n)))))))))
    {: nodes : roots :fairness spec.fairness}))

;; Tarjan's algorithm on an induced subgraph. Recompute components after
;; removing vertices that cannot recur on a strongly fair execution.
(fn components [nodes vertices]
  (let [index {} low {} active {} stack [] result []]
    (var serial 0)
    (fn visit [v]
      (set serial (+ serial 1))
      (tset index v serial)
      (tset low v serial)
      (tset active v true)
      (table.insert stack v)
      (each [_ edge (ipairs (. nodes v :edges))]
        (let [w edge.to]
          (when (. vertices w)
            (if (not (. index w))
                (do (visit w) (tset low v (math.min (. low v) (. low w))))
                (. active w)
                (tset low v (math.min (. low v) (. index w)))))))
      (when (= (. index v) (. low v))
        (let [component {}]
          (while (. active v)
            (let [w (table.remove stack)]
              (tset active w nil)
              (tset component w true)))
          (table.insert result component))))
    (each [v (pairs vertices)]
      (when (not (. index v)) (visit v)))
    result))

;; Connect representative internal edges by shortest paths, returning to
;; a bad state. Repeating this walk takes every required tag infinitely often.
(fn witness [nodes group start required]
  (local loop [])
  (var cursor start)
  (fn take [edge]
    (table.insert loop (or edge.choice edge.tag))
    (set cursor edge.to))
  (fn walk [target]
    (let [queue [cursor] prev {cursor true}]
      (each [_ v (ipairs queue) &until (. prev target)]
        (each [_ e (ipairs (. nodes v :edges))]
          (when (and (. group e.to) (not (. prev e.to)))
            (tset prev e.to [v e])
            (table.insert queue e.to))))
      (let [back []]
        (var v target)
        (while (not= v cursor)
          (let [[source edge] (. prev v)]
            (table.insert back edge)
            (set v source)))
        (for [i (length back) 1 -1] (take (. back i))))))
  (each [_ [source edge] (ipairs required)]
    (walk source)
    (take edge))
  (walk start)
  {:path (. nodes start :path) : loop :terminal (= 0 (length loop))})

;; For each enabled tag we need one internal edge with that tag. Otherwise
;; any fair recurrent subset must omit every vertex enabling the missing tag.
(fn inspect [nodes group fairness pending]
  (let [internal {} required []]
    (var bad nil)
    (each [v (pairs group)]
      (let [node (. nodes v)]
        (when (not node.goal) (set bad v))
        (each [_ e (ipairs node.edges)]
          (when (and (. group e.to) (not (. internal e.tag)))
            (tset internal e.tag true)
            (table.insert required [v e])))))
    (when bad
      (if (= 0 (length (. nodes bad :edges))) (witness nodes group bad [])
          (= 0 (length required)) nil
          (= fairness :none) (witness nodes group bad [(. required 1)])
          (let [subset {}]
            (var reduced false)
            (each [v (pairs group)]
              (if (accumulate [ok true _ e (ipairs (. nodes v :edges))]
                    (and ok (. internal e.tag)))
                  (tset subset v true)
                  (set reduced true)))
            (if reduced
                (do (table.insert pending subset) nil)
                (witness nodes group bad required)))))))

(fn M.check [graph]
  ;; M.graph only generates reachable vertices, including all suffix roots.
  (let [nodes graph.nodes
        pending [(collect [i (ipairs nodes)] i true)]]
    (assert (> (length nodes) 0) "empty progress graph")
    (var hit nil)
    (while (and (not hit) (> (length pending) 0))
      (each [_ group (ipairs (components nodes (table.remove pending))) &until hit]
        (set hit (inspect nodes group graph.fairness pending))))
    hit))

(set M.components components)
(set M.witness witness)

M

;; Label arrivals with an independently stated transition or terminal verdict.
;; Splitting a destination by verdict keeps two edges to the same state distinct
;; while preserving every outgoing choice, including fairness and scheduling.
(local interp (require :verification.reference.interpreter))
(local graph (require :verification.spec.graph))
(local M {})

(fn observe [g p from edge]
  (if p.terminal
      (let [v (if edge edge.to from)]
        (when (and (= 0 (length (. g.nodes v :edges))) (not (graph.atom g v p.terminal)))
          :bad))
      (and edge (= edge.tag p.tag))
      (let [vars {:action edge.action}
            env {: vars :helpers g.h.helpers :input (. g.env.domain.inputs edge.choice)}]
        (each [k value (pairs (. g.nodes from :path :state))] (tset vars (.. "pre." k) value))
        (when (interp.eval p.condition env)
          (each [k value (pairs (. g.nodes edge.to :path :state))] (tset vars (.. "post." k) value))
          (if (interp.eval p.conclusion env) :good :bad)))))

(fn observed [value] {:op :atom :expr {:op :observed : value}})

(fn M.lower [g p]
  (if p.body (values g p)
      (let [ids {} nodes [] roots []]
        (fn intern [v verdict]
          (let [key (.. v "/" (or verdict "other"))
                base (. g.nodes v)]
            (when (not (. ids key))
              (table.insert nodes {: v :path base.path :enabled base.enabled
                                   :observation verdict :edges []})
              (tset ids key (length nodes)))
            (. ids key)))
        (each [_ v (ipairs g.roots)]
          (table.insert roots (intern v (observe g p v nil))))
        (each [_ node (ipairs nodes)]
          (each [_ e (ipairs (. g.nodes node.v :edges))]
            (let [to (intern e.to (observe g p node.v e))]
              (table.insert node.edges {: to :tag e.tag :choice e.choice}))))
        (values {: nodes : roots :safety true :env g.env :m g.m :h g.h :src g.src}
                {:name p.name :at p.at :coverage (when p.tag (observed :good))
                 :body {:op :always :args [{:op :not :args [(observed :bad)]}]}}))))

M

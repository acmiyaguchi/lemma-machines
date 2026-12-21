;; Label arrivals with an independently stated transition or terminal verdict.
;; Splitting a destination by verdict keeps two edges to the same state distinct
;; while preserving every outgoing choice, including fairness and scheduling.
(local interp (require :verification.reference.interpreter))
(local graph (require :verification.spec.graph))
(local M {})

;; Judge one accepted step: true, false, or nil when the trigger is absent.
(fn M.judge [h p pre input step]
  (when (= input.type p.tag)
    (let [vars {:action step.action}
          env {: vars :helpers h.helpers : input}]
      (each [k value (pairs pre)] (tset vars (.. "pre." k) value))
      (when (interp.eval p.condition env)
        (each [k value (pairs step.successor)] (tset vars (.. "post." k) value))
        (each [_ o (ipairs (or h.ir.outputs []))] (tset vars (.. "emitted." o.kind) 0))
        (each [_ o (ipairs (or step.outputs []))]
          (let [k (.. "emitted." o.type)] (tset vars k (+ 1 (. vars k)))))
        (interp.eval p.conclusion env)))))

;; The first violating step in breadth-first order as an explorer path.
(fn M.violation [g p]
  (var found nil)
  (each [_ node (ipairs g.nodes) &until found]
    (each [_ e (ipairs node.edges) &until found]
      (let [successor (. g.nodes e.to :path :state)]
        (when (= false (M.judge g.h p node.path.state (. g.env.domain.inputs e.choice)
                                {:action e.action :outputs e.outputs : successor}))
          (set found [{:choice e.choice :state successor}])
          (var cursor node.path)
          (while cursor
            (table.insert found 1 {:choice cursor.choice :state cursor.state})
            (set cursor cursor.prev))))))
  found)

(fn observe [g p from edge]
  (if p.terminal
      (let [v (if edge edge.to from)]
        (when (and (= 0 (length (. g.nodes v :edges))) (not (graph.atom g v p.terminal)))
          :bad))
      edge
      (case (M.judge g.h p (. g.nodes from :path :state) (. g.env.domain.inputs edge.choice)
                     {:action edge.action :outputs edge.outputs
                      :successor (. g.nodes edge.to :path :state)})
        true :good
        false :bad)))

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

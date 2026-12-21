;; Finite model checking for Boolean combinations of always and eventually.
;; Guess each temporal subformula's truth at each position. Adjacent guesses
;; obey the one-step equations and recurrent guesses must discharge all debts.
(local graph (require :verification.spec.graph))
(local progress (require :verification.exploration.progress))
(local explorer (require :verification.exploration.explorer))
(local M {})

;; Compile Boolean operations into evaluators over a vertex and a vector of
;; guesses. A temporal operator allocates one bit, with inner operators first.
(fn compile [g slots x]
  (if (= x.op :atom)
      (let [truth (icollect [i (ipairs g.nodes)] (graph.atom g i x.expr))]
        (fn [v] (. truth v)))
      (let [args (icollect [_ a (ipairs x.args)] (compile g slots a))
            [a b] args]
        (fn temporal [always child]
          (table.insert slots {: always : child})
          (let [i (length slots)] (fn [_ bits] (. bits i))))
        (fn implies [v bits] (or (not (a v bits)) (b v bits)))
        (case x.op
          :and (fn [v bits] (accumulate [yes true _ test (ipairs args)] (and yes (test v bits))))
          :or (fn [v bits] (accumulate [yes false _ test (ipairs args)] (or yes (test v bits))))
          :not (fn [v bits] (not (a v bits)))
          :implies implies
          :always (temporal true a)
          :eventually (temporal false a)
          :leads-to (let [later (temporal false b)]
                      (temporal true (fn [v bits] (or (not (a v bits)) (later v bits)))))
          _ (error (.. "unknown temporal operator " x.op))))))

(fn product [g slots test]
  (let [nodes [] copies []]
    (each [v (ipairs g.nodes)]
      (local ids [])
      (tset copies v ids)
      (local bits [])
      (local fixed [])
      ;; G p = p and next(G p), F p = p or next(F p).
      ;; If p decides the answer now, the next bit is unconstrained.
      (fn assign [i]
        (if (> i (length slots))
            (do
              (table.insert nodes {: v :bits [(table.unpack bits)] :fixed [(table.unpack fixed)]
                                   :accept (test v bits) :edges [] :incoming []})
              (table.insert ids (length nodes)))
            (let [slot (. slots i)
                  forced (not= (slot.child v bits) slot.always)]
              (tset fixed i forced)
              (tset bits i (not slot.always))
              (assign (+ i 1))
              (when (not forced)
                (tset bits i slot.always)
                (assign (+ i 1))))))
      (assign 1))
    (each [i node (ipairs nodes)]
      (let [edges (. g.nodes node.v :edges)
            steps (if (= 0 (length edges)) [{:to node.v :choice 0}] edges)]
        (each [_ step (ipairs steps)]
          (each [_ to (ipairs (. copies step.to))]
            (let [dest (. nodes to)]
              (when (accumulate [ok true j value (ipairs node.bits)]
                      (and ok (or (. node.fixed j) (= value (. dest.bits j)))))
                (table.insert node.edges {: to :choice step.choice :tag step.tag})
                (table.insert dest.incoming {:from i :choice step.choice})))))))
    (values nodes copies)))

;; In a recurrent component each outstanding F p must see p, and each false
;; G p must see not p. Weak fairness also permits visiting a disabled state.
;; For a missing strongly fair tag, retry without any state enabling it.
(fn inspect [g nodes slots group pending]
  (let [steps {} taken {} required []]
    (each [i (pairs group)]
      (each [_ e (ipairs (. nodes i :edges))]
        (when (. group e.to)
          (tset steps i [i e])
          (when e.tag (tset taken e.tag [i e])))))
    (fn find-step [predicate]
      (accumulate [hit nil i step (pairs steps) &until hit]
        (when (predicate (. nodes i)) step)))
    (var valid (not= nil (next steps)))
    (each [j slot (ipairs slots) &until (not valid)]
      (let [step (find-step (fn [n] (or (. n.fixed j) (= (. n.bits j) slot.always))))]
        (if step (table.insert required step) (set valid false))))
    (each [tag mode (pairs g.env.fair) &until (not valid)]
      (fn disabled [n] (not (. g.nodes n.v :enabled tag)))
      (let [step (. taken tag)]
        (if step (table.insert required step)
            (= mode :weak-fair)
            (let [off (find-step disabled)]
              (if off (table.insert required off) (set valid false)))
            (let [subset {}]
              (each [i (pairs group)]
                (if (disabled (. nodes i)) (tset subset i true) (set valid false)))
              (when (not valid) (table.insert pending subset))))))
    (when valid
      (let [(start step) (next steps)]
        (when (= 0 (length required)) (table.insert required step))
        {: start : group : required}))))

;; Reverse reachability supplies a finite prefix from each admissible start.
(fn recurrent [g nodes slots]
  (let [pending [(collect [i (ipairs nodes)] i true)]
        routes {} queue []]
    (while (> (length pending) 0)
      (each [_ group (ipairs (progress.components nodes (table.remove pending)))]
        (let [cycle (inspect g nodes slots group pending)]
          (when cycle
            (tset routes cycle.start {: cycle})
            (table.insert queue cycle.start)))))
    (each [_ to (ipairs queue)]
      (each [_ e (ipairs (. nodes to :incoming))]
        (when (not (. routes e.from))
          (tset routes e.from {: to :choice e.choice})
          (table.insert queue e.from))))
    routes))

;; Choose the first bad arrival by suffix depth. Restrict the search to
;; product vertices with an admissible continuation, even under assumptions.
(fn first-bad [g nodes routes copies]
  (let [queue [] seen {}]
    (fn enqueue [i prev choice]
      (when (and (. routes i) (not (. seen i)))
        (tset seen i true)
        (table.insert queue {:id i : prev : choice})))
    (each [_ v (ipairs g.roots)]
      (each [_ i (ipairs (. copies v))]
        (when (. nodes i :accept) (enqueue i nil nil))))
    (var bad nil)
    (each [_ item (ipairs queue) &until bad]
      (let [node (. nodes item.id)]
        (if (= :bad (. g.nodes node.v :observation)) (set bad item)
            (each [_ e (ipairs node.edges)] (enqueue e.to item e.choice)))))
    (assert bad "missing bad arrival")
    (let [target bad.id steps []]
      (while bad.prev
        (table.insert steps 1 bad.choice)
        (set bad bad.prev))
      (values bad.id steps target))))

(fn replay [g nodes routes id ?steps ?target]
  (let [path []]
    (var prefix (. g.nodes (. nodes id :v) :path))
    (while prefix
      (table.insert path 1 {:state prefix.state :choice prefix.choice})
      (set prefix prefix.prev))
    (local start (length path))
    (var cursor (or ?target id))
    (var vertex (. nodes id :v))
    ;; Follow actual scheduled edges. Keep their snapshots as independent
    ;; expectations for replay and check that the scheduler cursor closes.
    (var violation (when (= :bad (. g.nodes vertex :observation)) (- start 1)))
    (fn advance [choice]
      (let [to (accumulate [dest nil _ e (ipairs (. g.nodes vertex :edges)) &until dest]
                  (when (= choice e.choice) e.to))]
        (set vertex (assert to "witness uses a disabled input"))
        (when (and (not violation) (= :bad (. g.nodes vertex :observation)))
          (set violation (length path)))
        (table.insert path {: choice :state (. g.nodes vertex :path :state)})))
    (each [_ choice (ipairs (or ?steps []))] (advance choice))
    (while (. routes cursor :to)
      (let [route (. routes cursor)]
        (when (> route.choice 0) (advance route.choice))
        (set cursor route.to)))
    (let [cycle (. routes cursor :cycle)
          loop (. (progress.witness nodes cycle.group cursor cycle.required) :loop)
          boundary (length path)
          terminal (= 0 (. loop 1))]
      (when (not terminal)
        (each [_ choice (ipairs loop)] (advance choice)))
      (assert (= vertex (. nodes cursor :v)) "witness loop did not close")
      {: start : boundary : terminal : path : violation
       :trace (explorer.replay g.src g.m g.env.domain path)})))

;; Existential search. A property fails exactly when its negation has a run
;; satisfying all assumptions. The same query tests feasibility and coverage.
(fn find-run [g ?body ?counterexample]
  (let [slots []
        assumptions (icollect [_ x (ipairs g.env.assume)] (compile g slots x))
        property (when ?body (compile g slots ?body))]
    (fn test [v bits]
      (and (or (not property) (not= (property v bits) (or ?counterexample false)))
           (accumulate [ok true _ a (ipairs assumptions)] (and ok (a v bits)))))
    (let [(nodes copies) (product g slots test)
          routes (recurrent g nodes slots)
          missing []]
      (var first nil)
      (each [_ root (ipairs g.roots)]
        (let [id (accumulate [hit nil _ i (ipairs (. copies root)) &until hit]
                    (when (and (. nodes i :accept) (. routes i)) i))]
          (if id (set first (or first id)) (table.insert missing root))))
      (values (if (and first ?counterexample g.safety)
                  (replay g nodes routes (first-bad g nodes routes copies))
                  (and first ?counterexample) (replay g nodes routes first)
                  first)
              missing))))

(fn M.infeasible [g]
  (let [(_ missing) (find-run g)] missing))

(fn M.check [g property]
  (let [hit (find-run g property.body true)
        vacuous []]
    (fn visit [x]
      (when (and (= x.op :leads-to)
                 (not (find-run g {:op :eventually :args [(. x.args 1)]})))
        (table.insert vacuous x.at))
      (each [_ child (ipairs (or x.args []))] (visit child)))
    (visit property.body)
    (when (and property.coverage (not hit)
               (not (find-run g {:op :eventually :args [property.coverage]})))
      (table.insert vacuous property.at))
    {:name property.name : hit : vacuous}))

M

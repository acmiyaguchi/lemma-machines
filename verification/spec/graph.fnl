;; Build reachable graphs of typed machine states paired with scheduler cursors.
;; Check each observed decision against compiled Lua before retaining an edge.
(local checked (require :verification.reference.checked))
(local interp (require :verification.reference.interpreter))
(local runner (require :verification.fixtures.runner))
(local diff (require :verification.replay.differential))
(local wire (require :lemma-machines.wire))
(local M {})

(fn compared [delta result]
  (when delta (error delta.report 0))
  (assert (not result.malformed) result.malformed)
  result)

(fn select-tag [order enabled cursor]
  (var tag nil)
  (var next-cursor cursor)
  (each [_ t (ipairs order.drain) &until tag]
    (when (. enabled t) (set tag t)))
  (let [n (length order.turns)]
    (for [offset 0 (- n 1) &until tag]
      (let [i (+ 1 (% (+ (- cursor 1) offset) n))
            t (. order.turns i)]
        (when (. enabled t)
          (set tag t)
          (set next-cursor (+ 1 (% i n)))))))
  (values tag next-cursor))

(fn M.build [src m env]
  (let [backend (checked.backend m runner.backends.compiled)
        prepared (backend.prepare src)
        handle (assert prepared.machine prepared.diagnostic)
        h (interp.load m)
        d env.domain
        starts []]
    (each [i args (ipairs d.params)]
      (let [r (compared (diff.initial backend h handle args))]
        (if r.state (table.insert starts {:choice i :state r.state})
            (assert (= :requirement (diff.failure r.raised)) r.raised))))
    (assert (> (length starts) 0) (.. env.name ": no successful initializations"))
    (fn explore [paths order exclude]
      (let [ids {} nodes [] roots []]
        (fn intern [path cursor]
          (let [s path.state
                key (.. cursor "/" (wire.write :trace (wire.slots m.state s)))]
            (when (not (. ids key))
              (let [inside (d.contains? s)]
                (assert (or inside d.open) (.. env.name ": domain escape " (runner.view s)))
                (table.insert nodes {: path : cursor :edges [] :enabled {} :outside (not inside)}))
              (tset ids key (length nodes)))
            (. ids key)))
        (each [_ path (ipairs paths)]
          (let [n (length nodes) i (intern path 1)]
            (when (> i n) (table.insert roots i))))
        (each [_ node (ipairs nodes)]
          (let [edges [] enabled {}]
            (each [choice input (ipairs d.inputs)]
              (when (not (or node.outside (. exclude input.type)))
                (let [r (compared (diff.transition backend h handle node.path.state input))]
                  (assert r.enabled r.enabled-raised)
                  (assert (not r.overlap?) (.. "overlapping actions for " input.type))
                  (when r.successor
                    (tset enabled input.type true)
                    (table.insert edges {:tag input.type : choice :state r.successor :action r.action
                                         :outputs r.outputs})))))
            (let [(tag cursor) (if order (select-tag order enabled node.cursor) (values nil 1))]
              (each [_ e (ipairs edges)]
                (when (or (not order) (= e.tag tag))
                  (let [to (intern {:state e.state :choice e.choice :prev node.path} cursor)]
                    (tset node.enabled e.tag true)
                    (table.insert node.edges {:tag e.tag :choice e.choice :action e.action :outputs e.outputs : to})))))))
        {: nodes : roots : env : h : src : m}))
    ;; Prefix reachability is unrestricted. Reset the scheduler at every cut.
    (if (next env.exclude)
        (let [prefix (explore starts nil {})]
          (explore (icollect [_ node (ipairs prefix.nodes)] node.path) env.schedule env.exclude))
        (explore starts env.schedule {}))))

(fn M.atom [g v expr]
  (if (= expr.op :observed) (= (. g.nodes v :observation) expr.value)
      (interp.eval expr {:state (. g.nodes v :path :state) :helpers g.h.helpers :vars {}})))

M

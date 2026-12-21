;; Generic finite-state breadth-first search for example machines.
(local M {})

(fn M.key [s fields]
  "One byte per number, since example domains are small, and text for the rest."
  (table.concat (icollect [_ f (ipairs fields)]
                  (let [v (. s f.name)]
                    (if (= :number (type v)) (string.char v) (.. (tostring v) ";"))))))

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

M

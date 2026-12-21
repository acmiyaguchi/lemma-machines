;; Small independent graphs distinguish persistence, fairness and deadlock.
(local progress (require :verification.exploration.progress))

(fn check [nodes ?fairness]
  (progress.check {: nodes :roots [1] :fairness (or ?fairness :strong)}))

(describe "eventually always"
  (fn []
    (it "rejects a cycle that repeatedly visits the goal and leaves"
      (fn []
        (let [hit (check [{:goal false :edges [{:tag :fix :to 2}]}
                          {:goal true :edges [{:tag :break :to 1}]}])]
          (assert.is_true (> (length hit.loop) 0))
          (assert.are.equal 0 (% (length hit.loop) 2))
          (each [i tag (ipairs hit.loop)]
            (assert.are.equal (if (= 1 (% i 2)) :fix :break) tag)))))
    (it "treats a deadlock as infinite stuttering"
      (fn []
        (assert.is_true (. (check [{:goal false :edges []}]) :terminal))
        (assert.is_nil (check [{:goal true :edges []}]))))
    (it "requires even intermittently enabled repairs under strong fairness"
      (fn []
        (let [nodes [{:goal false :edges [{:tag :a :to 2} {:tag :fix :to 3}]}
                     {:goal false :edges [{:tag :b :to 1}]}
                     {:goal true :edges []}]]
          (assert.truthy (check nodes :none))
          (assert.is_nil (check nodes))
          ;; A fair subcycle can avoid the state enabling fix altogether.
          (tset nodes 2 :edges [{:tag :b :to 1} {:tag :c :to 4}])
          (table.insert nodes {:goal false :edges [{:tag :b :to 2}]})
          (let [hit (assert (check nodes))]
            (assert.same {:b true :c true} (collect [_ tag (ipairs hit.loop)] tag true))))))))

;; A single machine snapshot needs two distinct scheduler cursors.
(describe "progress scheduler"
  (fn []
    (local lib (require :examples.lib))
    (local b (lib.machine :alternating))
    (b.field :work 0 0 1)
    (b.action :first "true" " :work 1")
    (b.action :second "true" " :work 1")
    (b.action :finish "(= state.work 1)" " :work 0")
    (local m (b.build))
    (fn spec []
      {:exclude [] :eventually-always (fn [s] (= 0 s.work)) :fairness :none
       :scheduler {:drain [:finish] :round-robin [:first :second]}})
    (it "drains before the next turn and remembers the cursor"
      (fn []
        (let [g (progress.graph m (spec))]
          (var v (. g.roots 1))
          (each [_ tag (ipairs [:first :finish :second :finish])]
            (let [edges (. g.nodes v :edges)]
              (assert.are.equal 1 (length edges))
              (assert.are.equal tag (. edges 1 :tag))
              (set v (. edges 1 :to))))
          (assert.are.equal (. g.roots 1) v))))
    (it "rejects an omitted turn or a misspelled exclusion"
      (fn []
        (let [s (spec)]
          (set s.exclude [:typo])
          (assert.has_error #(progress.graph m s))
          (set s.exclude [])
          (set s.scheduler.round-robin [:first])
          (assert.has_error #(progress.graph m s)))))))

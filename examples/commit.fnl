;; Two-phase commit, projected to TCommit. The declaration is problems/commit.fnl.
(local lib (require :examples.lib))
(local M {})
(local CODES {:working 0 :prepared 1 :committed 2 :aborted 3})

(fn M.build [mutant]
  (lib.problem :commit {:state {}}
    [(when mutant ["(and (for [i 1 n] (at state.seen i)))" "(or (for [i 1 n] (at state.seen i)))"])]))

(fn conflict [s]
  (or (and (= s.rm1 :committed) (= s.rm2 :aborted))
      (and (= s.rm2 :committed) (= s.rm1 :aborted))))

;; Projection to TCommit permits stuttering and one abstract RM step.
(fn refinement [a b]
  (let [(old new other) (if (= a.rm1 b.rm1)
                            (values a.rm2 b.rm2 a.rm1)
                            (do (assert (= a.rm2 b.rm2))
                                (values a.rm1 b.rm1 a.rm2)))]
    (assert (or (= old new)
                (and (= old :working) (= new :prepared))
                (and (= old :prepared) (= new :committed)
                     (or (= other :prepared) (= other :committed)))
                (and (or (= old :working) (= old :prepared))
                     (= new :aborted) (not= other :committed))))))

(fn M.run []
  (let [machine (M.build false)
        decisions {}
        waiting {}
        states (lib.search machine
                 (fn [s node]
                   (assert (not (conflict s)))
                   (when (or (= s.decision :commit) (= s.rm1 :committed) (= s.rm2 :committed))
                     (assert (and s.sent1 s.sent2)))
                   (tset decisions (+ (* 4 (. CODES s.rm1)) (. CODES s.rm2)) true)
                   (when (and (= s.rm1 s.rm2 :prepared) (= s.decision :none)
                              s.seen1 s.seen2)
                     (set waiting.node node))
                   false)
                 nil refinement)]
    (assert (= states 56))
    (assert (= 12 (lib.size decisions)))
    (lib.compare :Decisions decisions)
    (print states "protocol states, prepared participants wait for coordinator")
    (lib.replay machine waiting.node)
    (let [s waiting.node.state]
      (lib.transitions machine s
        (fn [next i]
          (let [tag (. machine.d.inputs i :type)]
            (when (not (or (= tag :commit) (= tag :abort)))
              (assert (= (lib.key s machine.m.state) (lib.key next machine.m.state))
                      "participants progressed without a coordinator decision")))))))
  (let [bad (M.build true)
        (_ hit) (lib.search bad conflict)]
    (lib.replay bad hit)))

M

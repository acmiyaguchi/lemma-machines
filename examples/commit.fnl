;; TwoPhase with durable prepare messages and a single coordinator decision.
(local lib (require :examples.lib))
(local M {})
(local [working prepared committed aborted] [0 1 2 3])

(fn M.build [mutant]
  (let [b (lib.machine :two-phase)]
    (b.field :tm 0 0 3)
    (for [i 1 2]
      (let [rm (.. "rm" i)
            sent (.. "sent" i)
            seen (.. "seen" i)
            idle (.. "(= state." rm " 0)")]
        (b.field rm working 0 3)
        (b.field sent 0 0 1)
        (b.field seen 0 0 1)
        (b.action (.. "prepare" i) idle (.. ":" rm " 1 :" sent " 1"))
        (b.action (.. "decline" i) idle (.. ":" rm " 3"))
        (b.action (.. "receive-prepare" i)
                  (.. "(and (= state.tm 0) (= state." sent " 1))") (.. ":" seen " 1"))
        (b.action (.. "receive-commit" i) "(= state.tm 2)" (.. ":" rm " 2"))
        (b.action (.. "receive-abort" i) "(= state.tm 3)" (.. ":" rm " 3"))))
    (b.action :commit (.. "(and (= state.tm 0) (" (if mutant "or" "and")
                          " (= state.seen1 1) (= state.seen2 1)))") ":tm 2")
    (b.action :abort "(= state.tm 0)" ":tm 3")
    (b.build)))

(fn conflict [s]
  (or (and (= s.rm1 committed) (= s.rm2 aborted))
      (and (= s.rm2 committed) (= s.rm1 aborted))))

;; Projection to TCommit permits stuttering and one abstract RM step.
(fn refinement [a b]
  (let [(old new other) (if (= a.rm1 b.rm1)
                            (values a.rm2 b.rm2 a.rm1)
                            (do (assert (= a.rm2 b.rm2))
                                (values a.rm1 b.rm1 a.rm2)))]
    (assert (or (= old new)
                (and (= old working) (= new prepared))
                (and (= old prepared) (= new committed)
                     (or (= other prepared) (= other committed)))
                (and (or (= old working) (= old prepared))
                     (= new aborted) (not= other committed))))))

(fn M.run []
  (let [machine (M.build false)
        decisions {}
        waiting {}
        states (lib.search machine
                 (fn [s node]
                   (assert (not (conflict s)))
                   (when (or (= s.tm committed) (= s.rm1 committed) (= s.rm2 committed))
                     (assert (= s.sent1 s.sent2 1)))
                   (tset decisions (+ (* 4 s.rm1) s.rm2) true)
                   (when (and (= s.rm1 s.rm2 prepared) (= s.tm 0)
                              (= s.seen1 s.seen2 1))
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

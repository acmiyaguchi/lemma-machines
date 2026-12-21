;; Observe one corrected-Chord notification by its issuing step in a replay.
;; Rewriting the same sender ID still replaces the earlier obligation.
(local M {})

(fn M.observe [machine last issued]
  (local path [])
  (var node last)
  (while node
    (tset path (+ node.depth 1) node)
    (set node node.prev))
  (fn event [i]
    (let [step (. path (+ i 1))
          tag (. machine.d.inputs step.choice :type)
          (op actor) (tag:match "^(%a+)%-(%d+)$")
          sender (tonumber actor)
          s step.state]
      ;; Stabilize can save a second query instead of notifying its head.
      (values tag sender
              (when (and (or (= op :stabilize) (= op :follow))
                         (= 0 (. s (.. :mail actor))))
                (. s (.. :succ actor "-1"))))))
  (assert (and (>= issued 1) (<= issued last.depth)) "missing issuing step")
  (let [(_ sender receiver) (event issued)]
    (assert receiver (.. "no notification at step " issued))
    (let [out {: sender : receiver : issued :status :pending}]
      (for [i (+ issued 1) last.depth &until out.resolved]
        (let [(tag _ dest) (event i)
              status (if (= tag (.. "notify-" receiver)) :delivered
                         (= tag (.. "fail-" receiver)) :cancelled
                         (= dest receiver) :replaced)]
          (when status
            (set out.status status)
            (set out.resolved i))))
      out)))

M

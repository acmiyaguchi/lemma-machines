;; Reproduce the original split, search for smaller witnesses, then
;; check structural safety and exercise delayed delivery under the fix.
(local lib (require :examples.lib))
(local history (require :examples.chord.traces.history))
(local network (require :examples.chord.network))
(local protocol (require :examples.chord.machine))
(local topology (require :examples.chord.contract))
(local M {})

(fn published [singleton pair]
  (let [path (history.split singleton (history.play singleton history.published))
        first (. path 8 :state)
        second (. path 18 :state)
        v (topology.inspect second 4 2)
        split (topology.inspect (. path 20 :state) 4 2)
        last (. path 22 :state)]
    (assert (= (lib.key first pair.m.state) (lib.key (pair.api.initial) pair.m.state)))
    (assert (and v.structural (= (length v.ring) 4) (= second.succ1-2 1) (= second.succ3-2 3)))
    (assert (and (= split.cycles 2) (= (. split.best 1) 1) (= (. split.best 3) 3)))
    (assert (and (= last.succ1-1 1) (= last.succ3-1 3) (= last.succ1-2 last.succ3-2 0)))))

(fn shortest [machine name depth]
  (let [start (os.clock)
        (drained first states examined) (history.shortest machine)]
    (assert (and (= first.depth depth) (= drained.depth (+ 1 depth))))
    (print (string.format "original %s: %d discovered, %d examined, split at %d, drained at %d, %.3fs CPU"
                          name states examined first.depth drained.depth (- (os.clock) start)))
    (history.split machine first)
    (history.split machine drained)))

(fn corrected [r expected-states expected-edges]
  (let [machine (protocol.corrected r)
        start (os.clock)
        incoming {}
        distance {}
        queue []]
    (fn key [s] (lib.key s machine.m.state))
    (fn observe [s]
      (let [v (network.check s r)]
        (when (and v.ideal (accumulate [idle true _ i (ipairs v.members)]
                             (and idle (= (. s (.. :mail i)) 0))))
          (tset distance (key s) 0)
          (table.insert queue (key s))))
      false)
    (var edges 0)
    (fn edge [pre post i]
      (set edges (+ 1 edges))
      ;; Keep the reverse graph of maintenance alone, excluding churn.
      (let [tag (. machine.d.inputs i :type)]
        (when (not (or (tag:match "^join") (tag:match "^fail")))
          (let [dest (key post)]
            (when (not (. incoming dest)) (tset incoming dest []))
            (table.insert (. incoming dest) (key pre))))))
    (let [states (lib.search machine observe nil edge)]
      (assert (and (= states expected-states) (= edges expected-edges)) "corrected search changed")
      ;; From each reachable state there must exist a finite route to
      ;; quiescent ideal lists. This says nothing about all fair schedules.
      (each [_ dest (ipairs queue)]
        (each [_ src (ipairs (or (. incoming dest) []))]
          (when (not (. distance src))
            (tset distance src (+ 1 (. distance dest)))
            (table.insert queue src))))
      (assert (= (length queue) states) "stranded after churn")
      (print (string.format "corrected r=%d: %d states, %d edges, %d queries, max shortest repair %d, %.3fs CPU"
                            r states edges (* states (length machine.d.inputs))
                            (. distance (. queue (length queue))) (- (os.clock) start))))
    machine))

(fn schedule [machine]
  (let [(node ticks rounds) (network.schedule machine)
        (_ trace) (lib.replay machine node)
        file (os.getenv :CHORD_TRACE)]
    (assert (and (= rounds 2) (= node.depth 27)))
    (print (string.format "ideal after %d maintenance rounds, drained at tick %d"
                          rounds (. ticks (length ticks))))
    (when file
      (with-open [f (assert (io.open file :wb))] (assert (f:write trace)))
      (print "saved" file))))

(fn M.run []
  (if (os.getenv :CHORD_REPLAY)
      (with-open [f (assert (io.open (os.getenv :CHORD_REPLAY) :rb))]
        (let [path (network.replay (protocol.corrected 3) (f:read :a))]
          (print (- (length path) 1) "steps verified on both backends")))
      (let [singleton (protocol.original true)
            pair (protocol.original)]
        (published singleton pair)
        (shortest singleton :singleton 14)
        (shortest pair :pair 11)
        (corrected 2 2577 12224)
        (schedule (corrected 3 17851 103210)))))

M

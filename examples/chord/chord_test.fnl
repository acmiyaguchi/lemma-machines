;; Handwritten graph and transition checks for the bounded Chord example.
(local history (require :examples.chord.traces.history))
(local lib (require :examples.lib))
(local network (require :examples.chord.network))
(local protocol (require :examples.chord.machine))
(local topology (require :examples.chord.contract))
(local wire (require :lemma-machines.wire))

(describe "Chord topology"
  (fn []
    (it "distinguishes an appendage from a second ring or a dead end"
      (fn []
        (let [s {:succ1-1 2 :succ1-2 0 :succ2-1 1 :succ2-2 0
                 :succ3-1 1 :succ3-2 0 :succ4-1 3 :succ4-2 0}
              v (topology.inspect s 4 2)]
          (assert.same [1 2] v.ring)
          (assert.is_true v.structural)
          (set s.succ3-1 4)
          (let [split (topology.inspect s 4 2)]
            (assert.are.equal 2 split.cycles)
            (assert.is_false split.structural))
          (set s.succ4-1 0)
          (let [detached (topology.inspect s 4 2)]
            (assert.are.equal 1 detached.cycles)
            (assert.is_false detached.connected)
            (assert.is_false detached.structural))
          (set s.succ3-2 1)
          (assert.is_true (. (topology.inspect s 4 2) :structural)))))
    (it "rejects a single ring in the wrong order"
      (fn []
        (let [v (topology.inspect {:succ1-1 3 :succ1-2 0 :succ2-1 1 :succ2-2 0
                                   :succ3-1 2 :succ3-2 0 :succ4-1 0 :succ4-2 0} 4 2)]
          (assert.are.equal 1 v.cycles)
          (assert.is_true v.connected)
          (assert.is_false v.ordered)
          (assert.is_false v.structural))))))

(describe "corrected Chord"
  (fn []
    (local m (protocol.corrected 3))
    (it "reports the full product without integer wraparound"
      (fn []
        ;; Twenty pointer fields with six choices and five mailboxes with eleven.
        (assert.are.equal "588827972930582347776" m.d.size)
        (assert.are.equal 6103515625 (. (protocol.original) :d :size))))
    (it "counts skipped IDs between backups even when live heads form a perfect ring"
      (fn []
        (let [s (m.api.initial)]
          (assert.same [1 3 4 5] (. (topology.inspect s 5 3) :principals))
          (set s.succ1-3 1)
          (let [v (topology.inspect s 5 3)]
            (assert.is_true v.structural)
            (assert.same [1 3 4] v.principals)
            (assert.is_false v.invariant)
            (assert.is_false v.ordered-lists)))))
    (it "admits a nonprincipal failure but protects the last four principals"
      (fn []
        (let [s (m.api.initial)
              joined (m.api.step s {:type :join-2-via-1})]
          (assert.same [] (m.api.enabled s {:type :fail-1}))
          (assert.same [] (m.api.enabled s {:type :join-2-via-4}))
          (assert.same [3 4 5 1] [joined.succ2-1 joined.succ2-2 joined.succ2-3 joined.pred2])
          (assert.same [] (m.api.enabled joined {:type :fail-1}))
          (assert.same [:do-fail-2] (m.api.enabled joined {:type :fail-2}))
          (assert.same s (m.api.step joined {:type :fail-2})))))
    (it "keeps the refreshed list when the saved candidate dies before the second query"
      (fn []
        (let [pending (history.play m [:join-2-via-1 :stabilize-2 :notify-3 :stabilize-1])
              failed (history.step m pending :fail-2)
              response (history.step m failed :follow-1)
              s response.state]
          (assert.are.equal 7 pending.state.mail1)
          (assert.same [] (m.api.enabled pending.state {:type :stabilize-1}))
          (assert.same [3 4 5 0 1] [s.succ1-1 s.succ1-2 s.succ1-3 s.mail1 s.mail3])
          (assert.are.equal 1 (. (history.step m response :notify-3) :state :pred3)))))
    (it "wraps a dead head's replacement padding through the least identifier"
      (fn []
        (let [full (history.play m [:join-2-via-1 :stabilize-2 :notify-3 :stabilize-1
                                    :follow-1 :notify-2 :stabilize-5 :notify-1
                                    :stabilize-4 :notify-5])
              failed (history.step m full :fail-3)
              s (. (history.step m failed :stabilize-2) :state)]
          (assert.is_true (. (topology.inspect full.state 5 3) :ideal))
          (assert.same [4 5 1 2] [s.succ2-1 s.succ2-2 s.succ2-3 s.mail4]))))
    (it "delivers in tick order and rejects a forged action with an unchanged state"
      (fn []
        (let [(node ticks rounds) (network.schedule m)
              trace (lib.capture m node)
              path (network.replay m trace)
              data (wire.read :trace trace)]
          (assert.same [0 1 2 4 5 6 9 10 12 12 13] (fcollect [i 1 11] (. ticks i)))
          (assert.are.equal 2 rounds)
          (assert.are.equal 5 (. path 11 :state :mail1))
          (assert.are.equal 0 (. path 12 :state :mail1))
          (assert.is_true (. (topology.inspect node.state 5 3) :ideal))
          (tset data.events 12 :action :do-notify-5)
          (let [(ok err) (pcall network.replay m (wire.write :trace data))]
            (assert.is_false ok)
            (assert.truthy (string.find err "trace differs after replay") err)))))))

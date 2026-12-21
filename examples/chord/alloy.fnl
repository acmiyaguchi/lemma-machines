;; Append concrete observations to temporary copies of Zave's models.
;; Only constrain state and event data here. The reference facts and
;; predicates decide whether each observation is possible.
(local fennel (require :fennel))
(set fennel.path (.. "./hosts/fennel/src/?.fnl;./?.fnl;" fennel.path))
(set fennel.macro-path (.. "./hosts/fennel/src/?.fnl;" fennel.macro-path))
(local history (require :examples.chord.traces.history))
(local network (require :examples.chord.network))
(local protocol (require :examples.chord.machine))
(local lib (require :examples.lib))
(local topology (require :examples.chord.contract))

(fn output [file]
  (let [f (assert (io.open (.. (assert (. arg 1)) "/" file ".als") :a))]
    (fn emit [fmt ...] (assert (f:write (string.format fmt ...) "\n")))
    (fn close [] (assert (f:close)))
    (emit "")
    (values emit close)))

(fn bindings [emit n]
  (emit "let n1 = ring/first |")
  (for [i 2 n] (emit "let n%d = ring/next[n%d] |" i (- i 1))))

(fn relation [emit name n read]
  (let [pairs (fcollect [i 1 n]
                (let [v (read i)]
                  (when (and v (not= v 0)) (.. "n" i "->" (if (= (type v) :number) (.. "n" v) v)))))]
    (if (= 0 (length pairs)) (emit "no %s" name)
        (emit "%s = %s" name (table.concat pairs " + ")))))

(fn event [m row]
  (let [tag (. m.d.inputs row.choice :type)
        (op peer) (tag:match "^(%a+)%-(%d+)")]
    (values op (tonumber peer))))

(fn original [emit m path label start finish bad]
  (local kinds {:join :Join :stabilize :Stabilize :notify :Notified
                :reconcile :Reconcile :fail :Fail :update :Update})
  (emit "run %s {" label)
  (bindings emit 4)
  (emit "let t%d = trace/first |" start)
  (for [k (+ start 1) finish]
    (emit "let t%d = trace/next[t%d], e%d = t%d.~pre |" k (- k 1) k (- k 1)))
  (emit "{")
  (var pending nil)
  (for [k start finish]
    (let [row (. path (+ k 1))
          s row.state
          v (topology.inspect s 4 2)]
      (when (> k start)
        (let [(op peer) (event m row)]
          (emit "e%d in %s and e%d.node = n%d" k (assert (. kinds op)) k peer)
          (when (= op :stabilize) (set pending k))
          (when (= op :notify)
            (emit "e%d.cause = e%d" k (assert pending))
            (set pending nil))))
      (relation emit (.. "succ.t" k) 4
                #(if (and bad (= k finish) (= $ 3)) 1 (. s (.. :succ $ "-1"))))
      (relation emit (.. "succ2.t" k) 4 #(. s (.. :succ $ "-2")))
      (relation emit (.. "prdc.t" k) 4 #(. s (.. :pred $)))
      (when (not (and bad (= k finish)))
        (relation emit (.. "bestSucc.t" k) 4 #(. v.best $))
        (emit "%sOneOrderedRing[t%d]" (if (and v.ordered (= v.cycles 1)) "" "not ") k)
        (emit "%sConnectedAppendages[t%d]" (if v.connected "" "not ") k))))
  (assert (not pending))
  (let [steps (- finish start)]
    (emit "} } for 1 but 4 Node, %d Event, %d Time expect %d"
          steps (+ steps 1) (if bad 0 1))))

(let [(emit close) (output :original)
      machine (protocol.original true)
      path (history.split machine (history.play machine history.published))]
  (original emit machine path :LemmaPublished 0 21 false)
  (original emit machine path :LemmaUpdate 20 21 false)
  (original emit machine path :LemmaBadUpdate 20 21 true)
  (each [_ m (ipairs [machine (protocol.original)])]
    (let [node (history.shortest m)
          label (if (= m machine) :LemmaSingleton :LemmaPair)]
      (original emit m (history.split m node) label 0 node.depth false)))
  (close))

(fn nodes [ids]
  (table.concat (icollect [_ i (ipairs ids)] (.. "n" i)) " + "))

(fn snapshot [emit name s]
  (let [v (network.check s 3)]
    (emit "%s.members = %s" name (nodes v.members))
    (emit "%s.principals = %s" name (nodes v.principals))
    (each [_ i (ipairs v.members)]
      (let [[a b c] (. v.lists i)]
        (emit "n%d.(%s.succ).list = 0->n%d + 1->n%d + 2->n%d" i name a b c)))
    (relation emit (.. name ".bestSucc") 5 #(. v.best $))
    (relation emit (.. name ".prdc") 5 #(. s (.. :pred $)))
    (relation emit (.. name ".status") 5
      (fn [i] (let [msg (. s (.. :mail i))] (if (> msg 5) :Stabilizing (> msg 0) :Rectifying))))
    (relation emit (.. name ".saved") 5
      (fn [i] (let [msg (. s (.. :mail i))] (if (> msg 5) (- msg 5) msg))))
    (emit "Invariant[%s] and OneOrderedRing[%s] and ConnectedAppendages[%s]" name name name)
    (emit "%sIdeal[%s]" (if v.ideal "" "not ") name)))

(fn corrected [emit m path k opposite]
  (local kinds {:join :Join :stabilize :StabilizeFromSuccessor :follow :StabilizeFromPredecessor
                :notify :Rectify :fail :Fail})
  (if (= k 0) (emit "run LemmaBlockedFail {")
      (emit "run Lemma%s%d {" (if opposite "Mismatch" "Step") k))
  (bindings emit 5)
  (emit "let a = (trace/first).~time, b = (trace/last).~time | {")
  (snapshot emit "a" (. path (math.max 1 k) :state))
  (if (= k 0)
      (emit "Fail[a,b,n1]")
      (let [row (. path (+ k 1))
            (op peer) (event m row)]
        (emit "%s[a,b,n%d]" (assert (. kinds op)) peer)
        (emit "%s{" (if opposite "not " ""))
        (snapshot emit "b" row.state)
        (emit "}")))
  (emit "} } for 5 but 2 Time, exactly 2 NetState, 6 Succs, 1 Base, 3 seq expect %d"
        (if opposite 0 1)))

(let [(emit close) (output :corrected)
      machine (protocol.corrected 3)
      node (network.schedule machine)
      path (lib.replay machine node)]
  (corrected emit machine path 0 true)
  (for [k 1 (- (length path) 1)]
    (corrected emit machine path k false)
    (corrected emit machine path k true))
  (close))

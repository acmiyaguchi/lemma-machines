;; Cross-check finite domains with TLC and native BFS. Keep all TLC files
;; isolated, including the metadata and traces written on a failing check.
(local fennel (require :fennel))
(set fennel.path (.. "./hosts/fennel/src/?.fnl;./?.fnl;" fennel.path))
(set fennel.macro-path (.. "./hosts/fennel/src/?.fnl;" fennel.macro-path))
(local proc (require :verification.lib.proc))
(local discovery (require :verification.machines.discovery))
(local mutants (require :verification.lib.mutants))
(local tla (require :verification.tla.tla))
(local checked (require :verification.reference.checked))
(local interp (require :verification.reference.interpreter))
(local runner (require :verification.fixtures.runner))
(local explorer (require :verification.exploration.explorer))
(local tlc (require :verification.tla.tlc))
(local parse (require :verification.spec.parse))
(local safety (require :verification.spec.safety))
(local graph (require :verification.spec.graph))

(fn run [model cfg]
  (let [dir (proc.mktemp-dir :lemma-tlc)]
    (assert (not= "" dir))
    (each [ext data (pairs {:tla model :cfg cfg})]
      (with-open [out (assert (io.open (.. dir "/Machine." ext) :w))]
        (out:write data)))
    (let [p (assert (io.popen (.. "cd " (proc.q dir)
                                  " && tlc -workers 1 -deadlock Machine 2>&1")))
          text (p:read :*a)
          ok (p:close)
          violation (text:match "Invariant (%w+) is violated")
          count (tonumber (text:match "(%d+) distinct states found"))]
      (proc.rm-rf dir)
      (assert (or (and count ok (text:find "No error has been found" 1 true))
                  violation) (proc.tail text 30))
      (print (.. "  TLC " (or violation "holds") (if count (.. ", " count " distinct, ") ", initial violation, ")
                 (or (text:match "Finished in (.-) at") "?")))
      (values count violation text))))

(fn replay [src m d id text ?properties]
  (let [path (tlc.path text m.state)
        last (. path (length path))
        h (interp.load m)
        index (tonumber (id:match "^Inv(%d+)$"))
        name (and index (. m.invariants index :name))
        property (. (or ?properties []) (tonumber (or (id:match "^Prop(%d+)$") 0)))]
    (if property
        ;; TLC reports the state. Supply the input whose step breaks the rule.
        (do
          (var found false)
          (each [i input (ipairs d.inputs) &until found]
            (when (< 0 (length (interp.enabled h last.state input)))
              (let [(successor action outputs) (interp.step h last.state input)]
                (when (= false (safety.judge h property last.state input
                                             {: successor : action : outputs}))
                  (table.insert path {:choice i :state successor})
                  (set found true)))))
          (assert found "no step violates the property"))
        name
        (assert (= name (explorer.bad-invariant h last.state name)) name)
        (= id :InDomain)
        (assert (not (d.contains? last.state)) "expected domain escape")
        (do
          ;; Determinism is a state predicate. Supply an offending input
          ;; to witness both guards at the final state.
          (assert (= id :Deterministic) id)
          (var found false)
          (each [i input (ipairs d.inputs) &until found]
            (when (> (length (interp.enabled h last.state input)) 1)
              (table.insert path {:choice i :state (interp.step h last.state input)})
              (set found true)))
          (assert found "no overlapping input")))
    (let [trace (explorer.replay src m d path)]
      (print (.. "  replayed " (- (length path) 1) " steps"))
      (values trace (length path)))))

(fn check [dir ?row]
  (let [filename (.. dir "/machine.fnl")
        original (runner.read-file filename)
        src {: filename :text (if ?row (mutants.replace-once original ?row.from ?row.to)
                                 original)}
        m (assert (checked.parse src.text filename))
        bounds (fennel.dofile (.. dir "/domain.fnl"))
        companion (.. dir "/verify.fnl")
        properties (case (proc.read companion)
                     text (parse.transitions m text companion)
                     _ [])
        (model cfg d) (tla.model m bounds properties)
        expected (?. ?row :expect)
        holds (or (= expected :survives) (= expected :induction))
        ;; An earlier overlap can mask a later invariant violation. Use the
        ;; same named predicate as Quint for those negative controls.
        index (accumulate [idx nil i inv (ipairs m.invariants)]
                (if (= expected (.. "inv_" (inv.name:gsub "-" "_"))) i idx))
        prop (accumulate [idx nil i p (ipairs properties)]
               (if (= expected (.. "prop_" (p.name:gsub "-" "_"))) i idx))
        target (and index (. m.invariants index :name))
        cfg (if index (cfg:gsub "INVARIANT [^\n]+" (.. "INVARIANT Inv" index (if d.open "" " InDomain")))
                prop (cfg:gsub "INVARIANT [^\n]+" (.. "INVARIANT Prop" prop (if d.open "" " InDomain"))) cfg)
        ;; These claim only that no reachable state breaks a generated invariant.
        cfg (if holds (cfg:gsub " Prop%d+" "") cfg)
        native (explorer.search m d nil target)]
    (print (.. dir " " (or (?. ?row :why) "reachable") " domain=" d.size))
    (let [(count violation text) (run model cfg)]
      (if (or (not expected) holds)
          (do
            (when violation (error (replay src m d violation text properties) 0))
            (assert (and native.complete? (= count native.states)) (runner.view native))
            (when (or (not ?row) (= expected :induction))
              (print (.. "  induction over " d.size " candidates"))
              ;; Properties are claims about reachable steps, not inductive ones.
              (let [(_ bad output) (run model (-> cfg (: :gsub "INIT Init" "INIT Induction")
                                                  (: :gsub " Prop%d+" "")))]
                (if ?row (assert bad "TLC induction missed mutant")
                    bad (error (replay src m d bad output) 0)))))
          (let [id (assert violation "TLC missed mutant")
                (trace depth) (replay src m d id text properties)]
            (assert (if prop (= id (.. "Prop" prop))
                        target
                        (and (= id (.. "Inv" index)) (= :invariant native.failure)
                             (= native.name target))
                        (and (= expected :deterministic) (= id :Deterministic)
                             (= native.failure :overlap)))
                    (.. "unexpected TLC verdict " id " for " expected))
            (let [path (if prop
                           (safety.violation (graph.build src m {:name dir :domain d :exclude {}})
                                             (. properties prop))
                           native.path)]
              (assert (= depth (length (assert path "native check missed the mutant")))
                      "different witness depths"))
            (when (os.getenv :SHOW_TRACE) (print trace)))))))

(each [_ dir (ipairs (if (> (length arg) 0) arg
                          (discovery.suites)))]
  (check dir)
  (each [_ row (ipairs (mutants.rows dir))] (check dir row)))

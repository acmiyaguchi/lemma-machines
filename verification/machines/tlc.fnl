;; Cross-check finite domains with TLC and native BFS. Keep all TLC files
;; isolated, including the metadata and traces written on a failing check.
(local fennel (require :fennel))
(set fennel.path (.. "./hosts/fennel/src/?.fnl;./?.fnl;./scripts/?.fnl;" fennel.path))
(set fennel.macro-path (.. "./hosts/fennel/src/?.fnl;" fennel.macro-path))
(local proc (require :verification.lib.proc))
(local mutants (require :verification.lib.mutants))
(local tla (require :verification.tla.tla))
(local interp (require :verification.reference.interpreter))
(local runner (require :verification.fixtures.runner))
(local explorer (require :verification.exploration.explorer))
(local tlc (require :verification.tla.tlc))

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

(fn replay [src m d id text]
  (let [path (tlc.path text)
        last (. path (length path))
        h (interp.load m)
        index (tonumber (id:match "^Inv(%d+)$"))
        name (and index (. m.invariants index :name))]
    (if name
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
        m (assert (interp.parse src.text filename))
        bounds (fennel.dofile (.. dir "/domain.fnl"))
        (model cfg d) (tla.model m bounds)
        expected (?. ?row :expect)
        ;; An earlier overlap can mask a later invariant violation. Use the
        ;; same named predicate as Quint for those negative controls.
        index (accumulate [idx nil i inv (ipairs m.invariants)]
                (if (= expected (.. "inv_" (inv.name:gsub "-" "_"))) i idx))
        target (and index (. m.invariants index :name))
        cfg (if index (cfg:gsub "INVARIANT [^\n]+" (.. "INVARIANT Inv" index " InDomain")) cfg)
        native (explorer.search m d nil target)]
    (print (.. dir " " (or (?. ?row :why) "reachable") " domain=" d.size))
    (let [(count violation text) (run model cfg)]
      (if (or (not expected) (= :survives expected))
          (do
            (when violation (error (replay src m d violation text) 0))
            (assert (and native.complete? (= count native.states)) (runner.view native))
            (when (not ?row)
              (print (.. "  induction over " d.size " candidates"))
              (let [(_ bad output) (run model (cfg:gsub "INIT Init" "INIT Induction"))]
                (when bad (error (replay src m d bad output) 0)))))
          (let [id (assert violation "TLC missed mutant")
                (trace depth) (replay src m d id text)]
            (assert (if target
                        (and (= id (.. "Inv" index)) (= :invariant native.failure)
                             (= native.name target))
                        (and (= expected :deterministic) (= id :Deterministic)
                             (= native.failure :overlap)))
                    (.. "unexpected TLC verdict " id " for " expected))
            (assert (= depth (length native.path)) "different witness depths")
            (when (os.getenv :SHOW_TRACE) (print trace)))))))

(each [_ dir (ipairs (if (> (length arg) 0) arg
                          (proc.lines "find verification/fixtures examples/counter examples/turn -name machine.fnl -exec dirname {} \\; | sort")))]
  (check dir)
  (each [_ row (ipairs (mutants.rows dir))] (check dir row)))

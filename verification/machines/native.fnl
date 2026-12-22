;; Check a trusted machine without Quint, TLC or Java:
;;
;;   native.fnl MACHINE DOMAIN.fnl [--checked FILE.ir] [--properties FILE] [--refines FILE]
;;
;; Explores every reachable state of the finite domain. Each state must satisfy
;; the invariants, each input must enable at most one action, and the compiled
;; Lua must agree with the reference interpreter on every query.
;; A machine with a checking block is explored together with that block.
;; MACHINE is a .fnl module, or a .ir file that any host exported. An export
;; leaves the block out, so --checked names a second one made with --checked.
;; --properties checks a companion (docs/verification-grammar.md).
;; --refines checks that every step is a step of another, shipped machine. Its
;; FILE is a trusted Fennel table: :policy (a path beside it), :state (state ->
;; policy state), :call (input, before, after -> policy input, or nil when the
;; policy is not called), and optionally :initial (parameters -> policy
;; parameters) and :outputs (outputs -> policy outputs).
(local fennel (require :fennel))
(local base (or (os.getenv :LEMMA_ROOT) "."))
(set fennel.path (.. base "/hosts/fennel/src/?.fnl;" base "/?.fnl;" fennel.path))
(set fennel.macro-path (.. base "/hosts/fennel/src/?.fnl;" fennel.macro-path))
(local check (require :verification.spec.check))
(local domain (require :verification.domains.domain))
(local explorer (require :verification.exploration.explorer))
(local checked (require :verification.reference.checked))
(local refinement (require :verification.correspondence.refinement))
(local runner (require :verification.fixtures.runner))
(local wire (require :lemma-machines.wire))

(fn usage []
  (io.stderr:write "usage: lemma-check MACHINE.fnl|MACHINE.ir DOMAIN.fnl [--checked FILE.ir] [--properties FILE] [--refines FILE]\n")
  (os.exit 2))
(fn source [filename]
  (let [(ok text) (pcall runner.read-file filename)]
    (when (not ok) (io.stderr:write "lemma-check: cannot read " filename "\n") (os.exit 2))
    {: filename : text}))

(var failed false)
(fn report [ok ...]
  (when (not ok) (set failed true))
  (print (.. (if ok "PASS " "FAIL ") (string.format ...))))

(fn explore [src bounds]
  (let [m (checked.load src)
        d (domain.build m bounds)
        (observe counts) (checked.coverage m d)
        r (explorer.validate src m d nil observe)]
    (report r.complete? "%s: %d reachable states, %d invariants%s%s" m.name r.states
            (length m.invariants)
            (if r.outside (.. ", " r.outside " steps left the domain and were not followed") "")
            (if r.complete? "" (.. ", " r.failure (if r.name (.. " " r.name) ""))))
    (when (and (not r.complete?) r.mismatch) (print (runner.view r.mismatch)))
    (when (and (not r.complete?) r.path (not r.mismatch) (not= r.failure :limit))
      (each [i node (ipairs r.path)]
        (print (.. "  " (if (= i 1) "start" (fennel.view (. d.inputs node.choice) {:one-line? true}))
                   " -> " (fennel.view node.state {:one-line? true})))))
    ;; An assumption that leaves out every call would make the laws vacuous.
    (when (and r.complete? counts)
      (when (< 0 counts.starts.excluded)
        (report true "%s: %d starts checked, %d excluded by requires" m.name counts.starts.offered
                counts.starts.excluded))
      (each [_ i (ipairs m.inputs)]
        (let [{: offered : excluded} (. counts.inputs i.kind)]
          (when (or (= 0 offered) (< 0 excluded))
            (report (< 0 offered) "%s input %s: %d calls offered, %d excluded by assumptions"
                    m.name i.kind offered excluded))))
      (each [_ a (ipairs m.actions)]
        (let [{: offered : excluded} (. counts.actions a.name)]
          (when (and (= 0 offered) (< 0 excluded))
            (report false "%s action %s: every one of its %d calls is excluded by assumptions"
                    m.name a.name excluded)))))
    r.complete?))

(fn properties [src file]
  (each [_ r (ipairs (check.run src (source file)))]
    (let [why (if r.hit "counterexample" (< 0 (length r.missing)) "no admissible run"
                  (< 0 (length r.vacuous)) "never triggered")]
      (report (not why) "%s/%s: %d states%s" r.environment r.name r.states
              (if why (.. ", " why) ""))
      (when (and r.hit r.hit.trace) (print (.. "  " r.hit.trace))))))

(fn refines [src bounds file]
  (let [spec (fennel.dofile file)
        dir (or (string.match file "^(.*/)[^/]*$") "")
        policy (assert spec.policy "a refinement needs :policy")
        path (if (string.match policy "^/") policy (.. dir policy))
        r (refinement.embed (refinement.relation src bounds) (source path) spec)]
    (report (not r.failure) "refines %s: %d calls, %d steps without a call%s" policy r.visible
            r.hidden (if r.failure (.. ", " r.failure) ""))
    (when r.trace (print (.. "  " r.trace)))))

(let [[machine bounds] arg
      options {}]
  (when (or (not bounds) (string.match machine "^%-") (string.match bounds "^%-")) (usage))
  (for [i 3 (length arg) 2]
    (let [name (string.match (. arg i) "^%-%-(%a+)$")]
      (when (or (not (. arg (+ i 1))) (not (or (= name :properties) (= name :refines) (= name :checked)))) (usage))
      (tset options name (. arg (+ i 1)))))
  (fn exported [file]
    (let [(ok m) (pcall wire.read :ir (. (source file) :text))]
      (when (not ok) (io.stderr:write "lemma-check: " file ": " (tostring m) "\n") (os.exit 2))
      m))
  (when (and options.checked (not (string.match machine "%.ir$"))) (usage))
  (let [src (if (string.match machine "%.ir$")
                (let [(ok pair) (pcall checked.exported machine (exported machine)
                                       (and options.checked (exported options.checked)))]
                  (when (not ok) (io.stderr:write "lemma-check: " pair "\n") (os.exit 1))
                  pair)
                (source machine))
        d (do (source bounds) (fennel.dofile bounds))]
    ;; Later checks assume a complete, deterministic graph.
    (when (explore src d)
      (when options.properties (properties src options.properties))
      (when options.refines (refines src d options.refines))))
  (when failed (os.exit 1)))

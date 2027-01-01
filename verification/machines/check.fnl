;; Check machines written with defmachine through the existing spec workflow.
;;
;;   fennel verification/machines/check.fnl [examples/<name> ...]
;;
;; Each dir holds machine.fnl (a defmachine module), domain.fnl (finite check
;; domains, see verification.quint.quint) and optionally mutants.tsv. For each:
;;   1. generate model.qnt, checks.tsv and verify.tsv into a temporary dir;
;;   2. simulate with verification/quint/scripts/check.fnl (every invariant must hold);
;;   3. prove with verification/quint/scripts/verify.fnl (induction and a bounded run);
;;   3b. check the model's pure definitions against every fixture case of the
;;      machine marked :quint-domain? true (verification/fixtures/cases), and
;;      require a negated case to be reported violated;
;;   4. apply each mutant to the machine source, regenerate, and require the
;;      named invariant to be violated, or no invariant to be violated when
;;      the row says `survives` (an independent reference must catch it).
;; Generated files are removed afterwards and never checked in.
;;
;; Env: MACHINES_VERIFY=0 skips step 3; MACHINES_MUTANT_SAMPLES (default 2000);
;;      QUINT (default quint).

(local fennel (require :fennel))
(set fennel.path (.. fennel.path ";./hosts/fennel/src/?.fnl"))

(local proc (require :verification.lib.proc))
(local discovery (require :verification.machines.discovery))
(local {: env : q} proc)
(local ir (require :lemma-machines.ir))
(local quint (require :verification.quint.quint))
(local runner (require :verification.fixtures.runner))

(local QUINT (env :QUINT :quint))
(local SAMPLES (env :MACHINES_MUTANT_SAMPLES :2000))

(var failures 0)

(fn report [ok msg]
  (print (.. (if ok "ok   " "FAIL ") msg))
  (when (not ok) (set failures (+ failures 1))))

(fn find-machine [text path]
  (var found nil)
  (each [ok form (fennel.parser text path)]
    (assert ok (.. "parse error in " path))
    (when (and (fennel.list? form) (fennel.sym? (. form 1))
               (= :defmachine (tostring (. form 1))))
      (assert (not found) (.. path " defines more than one machine"))
      (set found form)))
  (or found (error (.. "no defmachine form in " path) 0)))

(fn elaborate [text path]
  (let [checker (ir.new {:sym? fennel.sym?
                         :list? fennel.list?
                         :sequence? fennel.sequence?})]
    (ir.checked (checker.elaborate-form (find-machine text path)))))

(fn write [path text]
  (let [f (assert (io.open path :w))]
    (f:write text)
    (f:close)))

(fn companion [m dir]
  "The transition properties of dir/verify.fnl, or none."
  (let [path (.. dir :/verify.fnl)]
    (case (proc.read path)
      text ((. (require :verification.spec.parse) :transitions) m text path)
      _ [])))

(fn generate [m domains source out properties]
  (os.execute (.. "mkdir -p " (q out)))
  (write (.. out :/model.qnt) (quint.model m domains source properties))
  (write (.. out :/checks.tsv) (quint.checks m properties))
  (write (.. out :/verify.tsv) (quint.verify m (or domains.steps 10) properties)))

(local mutants (require :verification.lib.mutants))

(fn simulate [model invariant steps]
  "Run quint simulation; returns :violated, :holds or :error with output."
  (let [out (proc.output (.. (q QUINT) " run --invariant=" (q invariant)
                             " --max-samples=" SAMPLES " --max-steps=" steps " "
                             (q model) " 2>&1; echo \"exit=$?\""))]
    (values (if (string.find out "%[violation%]") :violated
                (and (string.find out "%[ok%]") (string.find out "exit=0$")) :holds
                :error) out)))

(fn fixture-cases [source]
  "The handwritten fixture cases the generated model must agree with."
  (let [out []]
    (each [_ file (ipairs (runner.corpus))]
      (each [_ c (ipairs (runner.load file))]
        (when (and (= c.machine source) c.quint-domain? (not c.pending))
          (table.insert out c))))
    out))

(fn constant-invariant [model invariant]
  "Run a state-independent invariant of the conform module: one short sample
   is enough. Returns :violated, :holds or :error with output."
  (let [out (proc.output (.. (q QUINT) " run --main=conform --invariant="
                             (q invariant)
                             " --max-samples=1 --max-steps=1 " (q model)
                             " 2>&1; echo \"exit=$?\""))]
    (values (if (string.find out "%[violation%]") :violated
                (and (string.find out "%[ok%]") (string.find out "exit=0$")) :holds
                :error) out)))

(fn check-conformance [dir m source out]
  (let [cases (fixture-cases source)]
    (when (< 0 (length cases))
      (let [model (.. out :/conform.qnt)]
        (write model (quint.conformance m cases))
        (each [_ [inv want what] (ipairs [[:conformance
                                           :holds
                                           (.. (length cases)
                                               " fixture cases agree with the generated model")]
                                          [:conformanceNegative
                                           :violated
                                           "negative control: a negated fixture case is reported violated"]])]
          (let [(got output) (constant-invariant model inv)]
            (report (= got want)
                    (.. dir ": " what
                        (if (= got want) ""
                            (.. "; got " got "\n" (proc.tail output 8)))))))))))

(fn check-dir [dir]
  (let [dir (string.gsub dir "/+$" "")
        source (.. dir :/machine.fnl)
        text (or (proc.read source) (error (.. "cannot read " source) 0))
        domains (fennel.dofile (.. dir :/domain.fnl))
        steps (tostring (or domains.steps 10))
        work (proc.output "mktemp -d")
        out (.. work :/model)
        m (elaborate text source)]
    (generate m domains source out (companion m dir))
    (report true (.. dir ": generated " (length m.actions) " actions, "
                     (length m.invariants) " invariants"))
    (report (proc.ok? (.. "fennel verification/quint/scripts/check.fnl " (q out)))
            (.. dir ": simulation of the generated model"))
    (when (not= (env :MACHINES_VERIFY :1) :0)
      (report (proc.ok? (.. "fennel verification/quint/scripts/verify.fnl " (q out)))
              (.. dir ": Apalache obligations of the generated model")))
    (check-conformance dir m source out)
    (each [k row (ipairs (mutants.rows dir))]
      (let [mdir (.. work :/mutant k)
            (ok err) (pcall #(let [mutant (elaborate (mutants.replace-once text row.from
                                                                           row.to)
                                                     source)]
                               (generate mutant domains source mdir (companion mutant dir))))]
        (if (not ok)
            (report false (.. dir ": mutant " k " did not generate: "
                              (tostring err)))
            (let [holds (or (= row.expect :survives) (= row.expect :induction))
                  inv (if holds :allInvariants row.expect)
                  (got output) (simulate (.. mdir :/model.qnt) inv steps)
                  want (if holds :holds :violated)]
              ;; Its reachable states are safe, but its invariants alone do not
              ;; show that. This is the negative control for the induction.
              (when (and (= row.expect :induction) (not= (env :MACHINES_VERIFY :1) :0))
                (let [text (proc.output (.. "fennel verification/quint/scripts/verify.fnl "
                                            (q mdir) " 2>&1"))
                      ok (and (string.find text "inductive: inductiveInv -> counterexample" 1 true)
                              (string.find text "-> bounded-safe" 1 true))]
                  (report ok (.. dir ": mutant " k " (" row.why ") -> induction "
                                 (if ok "finds a counterexample"
                                     (.. "did not fail alone\n" (proc.tail text 8)))))))
              (report (= got want)
                      (.. dir ": mutant " k " (" row.why ") -> " inv " " got
                          (if (= got want) ""
                              (.. "; expected " want "\n" (proc.tail output 8)))))))))
    (os.execute (.. "rm -rf " (q work)))))

(let [dirs (if (< 0 (length arg)) arg
               (discovery.suites))]
  (each [_ dir (ipairs dirs)]
    (let [(ok err) (pcall check-dir dir)]
      (when (not ok)
        (report false (.. dir ": " (tostring err))))))
  (print (.. "machines: " failures " failed"))
  (os.exit (if (= failures 0) 0 1)))

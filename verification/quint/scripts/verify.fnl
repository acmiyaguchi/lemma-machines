;; Proof obligations for explicit generated-model directories, checked with Apalache.
;;
;;   fennel verification/quint/scripts/verify.fnl MODEL-DIR [MODEL-DIR ...]
;;
;; Simulation supplies sampled evidence. This
;; script checks only the obligations a spec dir declares in verify.tsv, each a
;; proof Apalache can finish:
;;
;;   <main[@step]> <TAB> <invariants> <TAB> <mode> <TAB> <steps> <TAB> <seconds> <TAB> <why>
;;
;;   mode bounded    no execution of up to <steps> steps violates <invariants>
;;                   (space-separated); `quint verify --max-steps`.
;;   mode inductive  <invariants> is one inductive invariant: it holds initially
;;                   and every step preserves it, so it holds at any depth.
;;                   Alone it runs `quint verify --inductive-invariant`. A
;;                   second word names an action that starts from any state
;;                   satisfying it. Then the initial states and one step from
;;                   that action are checked in turn, and both must pass.
;;   <seconds>       time budget; exceeding it is reported as `timeout`.
;;   <why>           why this bound (or why induction) is enough, e.g. the
;;                   length of the known counterexample it must cover.
;;   main@action     names the step action (default `step`).
;;
;; verify-deep.tsv, same format, holds the expensive obligations whose
;; evidence the cheaper checks already cover (sampled refinement monitors in
;; simulation, the plain inductive invariants here); they run only with
;; SPEC_VERIFY_DEEP=1.
;;
;; Each obligation reports one of: bounded-safe, inductive, counterexample,
;; unsupported (Apalache rejected the model), timeout, error. Only bounded-safe
;; and inductive pass.
;;
;; Obligations run on up to SPEC_VERIFY_JOBS slots (default 4), each with its own
;; Apalache server (a JVM with a 4 GB heap, plus Z3); a slot takes the next
;; obligation as soon as its previous one finishes.
;;
;; Env: QUINT, APALACHE (default apalache-mc), SPEC_VERIFY_JOBS, SPEC_VERIFY_DEEP,
;;      SPEC_VERIFY_PORT (first of the consecutive server ports; by default a
;;      free range is chosen, so concurrent runs do not collide).


(local proc (require :verification.lib.proc))
(local {: env : q} proc)

(local QUINT (env :QUINT :quint))
(local APALACHE (env :APALACHE :apalache-mc))
(local JOBS (tonumber (env :SPEC_VERIFY_JOBS :4)))
(local GIVEN-PORT (os.getenv :SPEC_VERIFY_PORT))
(var PORT0 (tonumber (or GIVEN-PORT 0)))
(local FILES (if (= (env :SPEC_VERIFY_DEEP :0) :1)
                 [:verify.tsv :verify-deep.tsv]
                 [:verify.tsv]))

(fn obligations [args]
  (when (= 0 (length args))
    (io.stderr:write "error: provide at least one generated model directory\n")
    (os.exit 2))
  (let [dirs args
        out []]
    (each [_ d (ipairs dirs)]
      (let [dir (string.gsub d "/+$" "")]
        (each [_ file (ipairs [:model.qnt :verify.tsv])]
          (when (not (proc.read (.. dir "/" file)))
            (io.stderr:write (.. "error: cannot read " dir "/" file "\n"))
            (os.exit 2)))
        (local before (length out))
        (each [_ file (ipairs FILES)]
          (each [line (string.gmatch (.. (or (proc.read (.. dir "/" file)) "")
                                         "\n")
                                     "([^\n]*)\n")]
            (when (and (not= line "") (not (string.find line "^#")))
              (let [[main invs mode steps secs] (icollect [f (string.gmatch (.. line
                                                                                "\t")
                                                                            "([^\t]*)\t")]
                                                  f)]
                (table.insert out {: dir : main : invs : mode : steps : secs}))))
          (when (and (= file :verify.tsv) (= before (length out)))
            (io.stderr:write (.. "error: no obligations in " dir "/verify.tsv\n"))
            (os.exit 2)))))
    out))

(fn listening? [port]
  ;; Apalache 0.56 announces itself before binding. If Quint connects
  ;; in that interval it tries to launch a second JVM on the same port.
  (proc.ok? (.. "bash -c " (q (.. ": >/dev/tcp/127.0.0.1/" port)) " 2>/dev/null")))

(fn free-range [slots]
  "A random range of free ports below the usual ephemeral ones."
  (math.randomseed (tonumber (proc.output "od -An -N6 -tu8 /dev/urandom")))
  (var found nil)
  (for [_ 1 50 &until found]
    (let [first (math.random 10240 (- 32768 slots))]
      (when (not (faccumulate [busy false k 0 (- slots 1) &until busy]
                   (listening? (+ first k))))
        (set found first))))
  (assert found "no free ports for Apalache"))

(fn stop-servers! [pids]
  (each [_ pid (ipairs pids)]
    (os.execute (.. "kill " pid " 2>/dev/null")))
  ;; The next machine can immediately reuse these same ports.
  (each [i _ (ipairs pids)]
    (for [_ 1 50 &until (not (listening? (+ PORT0 i -1)))]
      (os.execute "sleep 0.1"))))

(fn start-servers! [work slots]
  "One Apalache server per slot; returns their pids, or nil after reporting
   the first that does not come up."
  (let [pids (fcollect [k 0 (- slots 1)]
               (let [port (+ PORT0 k)]
                 (proc.output (.. (q APALACHE) " server --port=" port
                                  " --out-dir=" (q (.. work :/apalache- port))
                                  " > " (q (.. work :/server- port :.log))
                                  " 2>&1 & echo $!"))))]
    (var ok true)
    (for [k 0 (- slots 1) &until (not ok)]
      (let [port (+ PORT0 k)
            log (.. work :/server- port :.log)
            deadline (+ (os.time) 120)]
        (var ready false)
        (while (and ok (not ready))
          (let [text (or (proc.read log) "")]
            (if (or (>= (os.time) deadline)
                    (string.find text "Error while starting Apalache server" 1 true)
                    (not (proc.ok? (.. "kill -0 " (. pids (+ k 1)) " 2>/dev/null"))))
                (do
                  (io.stderr:write (.. "error: Apalache server on port " port
                                       " did not start\n" (proc.tail text 5)))
                  (set ok false))
                (and (string.find text "server is running" 1 true) (listening? port))
                (set ready true)
                (os.execute "sleep 0.1"))))))
    (if ok pids (do (stop-servers! pids) nil))))

(fn obligation-job [results i ob timeout?]
  (let [(main step) (let [(m s) (string.match ob.main "^(.-)@(.+)$")]
                      (if m (values m s) (values ob.main :step)))
        (inv start) (string.match ob.invs "^(%S+) (%S+)$")
        split (and (= ob.mode :inductive) start)
        shown (if split inv ob.invs)
        flags (if split
                  (.. "--init=" (q start) " --invariant=" (q inv) " --max-steps=1")
                  (= ob.mode :inductive)
                  (.. "--inductive-invariant=" (q ob.invs) " --max-steps=1")
                  (.. "--invariants "
                      (table.concat (icollect [inv (string.gmatch ob.invs "%S+")]
                                      (q inv))
                                    " ") " --max-steps="
                      (q ob.steps)))]
    (var started (os.time))
    {:cmd (fn [slot]
            (set started (os.time))
            (fn verify [flags]
              (.. (if timeout? (.. "timeout " (q ob.secs) " ") "") (q QUINT)
                  " verify --server-endpoint=127.0.0.1:" (+ PORT0 slot -1)
                  " --main=" (q main) " --step=" (q step) " " flags " "
                  (q (.. ob.dir :/model.qnt))))
            (if split
                (.. "{ " (verify (.. "--invariant=" (q inv) " --max-steps=0")) " && "
                    (verify flags) "; }")
                (verify flags)))
     :done (fn [code res]
             (let [took (- (os.time) started)
                   got (if (and (= code 0) (string.find (.. "\n" res) "\n%[ok%]"))
                           (if (= ob.mode :inductive) :inductive
                               (.. "bounded-safe (" ob.steps " steps)"))
                           (= code 124)
                           (.. "timeout (" ob.secs "s)")
                           (string.find (.. "\n" res) "\n%[violation%]")
                           :counterexample
                           (let [low (string.lower res)]
                             (or (string.find low "input error" 1 true)
                                 (string.find low "not supported" 1 true)
                                 (string.find low :unsupported 1 true)))
                           :unsupported
                           :error)
                   head (.. ob.dir " " main " " ob.mode ": " shown " -> " got " [" took
                            "s]")]
               (tset results i
                     (if (or (= got :inductive)
                             (string.find got "^bounded%-safe"))
                         (.. "ok   " head "\n")
                         (.. "FAIL " head "\n"
                             (proc.tail res 30
                                        #(not (string.find $1 "^%[DEBUG%]"))))))
               nil))}))

(fn main [args]
  (local obs (obligations args))
  (each [_ tool (ipairs [QUINT APALACHE :bash])]
    (when (not (proc.ok? (.. "command -v " (q tool) " >/dev/null 2>&1")))
      (io.stderr:write (.. "error: " tool " not found (use nix develop)\n"))
      (os.exit 127)))
  (assert (and (= :integer (math.type JOBS)) (> JOBS 0)) "invalid SPEC_VERIFY_JOBS")
  (local slots (math.min JOBS (length obs)))
  (when (not GIVEN-PORT) (set PORT0 (free-range slots)))
  (assert (and (= :integer (math.type PORT0)) (> PORT0 0) (<= PORT0 (- 65536 slots)))
          "invalid SPEC_VERIFY_PORT range")
  (for [k 0 (- slots 1)]
    (when (listening? (+ PORT0 k))
      (io.stderr:write (.. "error: Apalache port " (+ PORT0 k) " already in use\n"))
      (os.exit 1)))
  (let [work (proc.mktemp-dir :fen-spec-verify)
        servers (start-servers! work slots)
        results {}
        timeout? (proc.ok? "command -v timeout >/dev/null 2>&1")]
    (let [(ok? err) (if servers
                        (pcall proc.pool!
                               (icollect [i ob (ipairs obs)]
                                 (obligation-job results i ob timeout?))
                               slots)
                        true)]
      (when servers (stop-servers! servers))
      (proc.rm-rf work)
      (when (not ok?) (error err 0)))
    (var fail (if servers 0 1))
    (each [i _ (ipairs obs)]
      (let [r (. results i)]
        (if r
            (do
              (io.write r)
              (when (string.find r "^FAIL") (set fail (+ fail 1))))
            (set fail (+ fail 1)))))
    (let [missing (- (length obs) (length (icollect [_ r (pairs results)] r)))]
      (when (< 0 missing)
        (print (.. "error: " missing " obligation(s) produced no result"))))
    (print (.. "verify: " (length obs) " obligations, " fail " failed"))
    (os.exit (if (= fail 0) 0 1))))

(main arg)

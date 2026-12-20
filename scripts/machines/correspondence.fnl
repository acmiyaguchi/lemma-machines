;; Exhaustive tutorial comparison. Preserve input identity in TLC's graph
;; even when several choices lead to the same machine state.
(local fennel (require :fennel))
(set fennel.path (.. "./src/?.fnl;./?.fnl;./scripts/?.fnl;" fennel.path))
(set fennel.macro-path (.. "./src/?.fnl;" fennel.macro-path))
(local explorer (require :spec.machines.explorer))
(local interp (require :spec.machines.interpreter))
(local runner (require :spec.machines.fixtures.runner))
(local quint (require :lemma-machines.quint))
(local tla (require :lemma-machines.tla))
(local proc (require :lib.proc))
(local edit (. (require :lib.mutants) :replace-once))
(local work (assert (. arg 1)))
(local filename "spec/machines/tutorial/machine.fnl")
(local text (runner.read-file filename))
(local m (assert (interp.parse text filename)))
(local bounds (fennel.dofile "spec/machines/tutorial/domain.fnl"))
(local (model cfg d) (tla.model m bounds))

(fn write [name body]
  (with-open [f (assert (io.open (.. work "/" name) :w))] (f:write body)))

(fn run [cmd]
  (let [ok (os.execute (.. "cd " (proc.q work) " && " cmd " >log 2>&1"))
        log (runner.read-file (.. work "/log"))]
    (assert ok log)
    log))

(local expected {})
(local tests [])
(fn test [name claim]
  (table.insert tests (.. "  run " name "Test = assert(" claim ")")))

(fn edge [pre k action post]
  (.. (if pre (runner.view pre) "init") " #" k " " action " -> " (runner.view post)))

(fn observe [pre k r]
  (let [post (or r.state r.successor)
        id (if pre
               (.. "limit" pre.limit "count" pre.count pre.mode (or pre.note "Absent")
                   "choice" k "expect" (quint.mangle (or r.action :disabled)))
               (.. "init" k))
        input (. d.inputs k)]
    (when post (tset expected (edge pre k (or r.action :init) post) true))
    (if pre
        (test id (.. "and { accepts(" (quint.state-literal m pre) ", "
                     (quint.input-literal m input) ") == " (if post "true" "false") ", "
                     (quint.expectation m {: pre : input :enabled r.enabled : post}) " }"))
        (test id (quint.expectation m {:init (. d.params k) : post})))))

(local result (explorer.validate {: filename : text} m d nil observe))
(assert result.complete? (runner.view result))
(test :domains (.. "P_limit == Set(1, 2, 3) and INPUTS == Set("
                   (table.concat (icollect [_ i (ipairs d.inputs)] (quint.input-literal m i)) ", ") ")"))
(write "model.qnt" (.. (assert (string.match (quint.model m bounds) "^(.*)}%s*$"))
                       (table.concat tests "\n") "\n}\n"))
(local log (run "quint test model.qnt --backend=typescript"))
(assert (= (length tests) (tonumber (log:match "(%d+) passing"))) log)
(print "Quint pure relation:" (length tests) "checks passed")

;; TLC 2.19 DOT labels contain escaped newlines and hex-encoded strings.
(fn decode [s]
  (when s (pick-values 1 (s:gsub "%x%x" #(string.char (tonumber $ 16))))))

(fn graph []
  (let [nodes {} edges [] actual {}]
    (each [line (io.lines (.. work "/graph.dot"))]
      (let [(a b) (line:match "^(%-?%d+) %-> (%-?%d+)")
            id (line:match "^(%-?%d+) %[label=")]
        (if a (table.insert edges [a b])
            id
            (let [note (assert (line:match "f6E6F7465 |%-> <<(.-)>>"))
                  s {:count (tonumber (assert (line:match "f636F756E74 |%-> (%d+)")))
                     :limit (tonumber (assert (line:match "f6C696D6974 |%-> (%d+)")))
                     :mode (decode (assert (line:match "f6D6F6465 |%-> ..x(%x+)")))
                     :note (when (not= note "") (decode (assert (note:match "..x(%x+)"))))}
                  k (assert (line:match "choice = (%d+)"))
                  action (assert (line:match "taken = ..([%w%-]+)"))]
              (tset nodes id {: s : k : action})
              (when (line:find "style = filled")
                (tset actual (edge nil k action s) true))))))
    (each [_ [a b] (ipairs edges)]
      (let [{: s : k : action} (assert (. nodes b))]
        (tset actual (edge (. nodes a :s) k action s) true)))
    actual))

;; Record the first true guard as an extra observable. Deterministic
;; (already checked by TLC) rules out a second simultaneous match.
(local guards (table.concat (icollect [i a (ipairs m.actions)]
                              (.. "IF Guard" i "(Inputs[k]) THEN \"" a.name "\" ELSE ")) ""))
(local tagged (-> model
                  (edit "VARIABLES s, choice" "VARIABLES s, choice, taken")
                  (edit "choice = k" "taken = \"init\" /\\ choice = k")
                  (edit "choice' = k" (.. "taken' = (" guards "\"none\") /\\ choice' = k"))))
(write "Machine.cfg" (edit cfg "VIEW Projection" ""))

(fn compare [body ?direction ?witness]
  (write "Machine.tla" body)
  (run "tlc -workers 1 -deadlock -dump dot graph Machine")
  (let [actual (graph)]
    (var count 0)
    (each [_ [direction left right] (ipairs [[:missing expected actual] [:extra actual expected]])]
      (each [key (pairs left)]
        (when (not (. right key))
          (print direction key)
          (assert (and (= direction ?direction) (= key ?witness)) key)
          (set count (+ count 1)))))
    (assert (= count (if ?direction 1 0)) "unexpected number of edge differences")))

(compare tagged)
(print "TLC matched" result.initials "roots and" result.edges "edges")
(local start {:count 0 :limit 1 :mode :counting})
(local accept "Accept(Inputs[k])")
(compare (edit tagged accept (.. "(" accept " /\\ ~(k = 2 /\\ s.f6C696D6974 = 1))"))
         :missing (edge start 2 :add-to-limit {:count 1 :limit 1 :mode :stopped :note :limit}))
(compare (edit tagged accept (.. "(" accept " \\/ (k = 1 /\\ s.f6C696D6974 = 1 /\\ s.f6D6F6465 = \"x636F756E74696E67\"))"))
         :extra (edge start 1 :none start))

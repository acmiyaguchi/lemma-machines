;; Check labeled TLA+ edges in both directions. A choice is part of a TLC
;; node until we read the edge. Projecting earlier loses parallel inputs.
(local runner (require :verification.fixtures.runner))
(local interp (require :verification.reference.interpreter))
(local edit (. (require :verification.lib.mutants) :replace-once))
(local M {})

;; Describe native values independently of the adapter. Match DOT records by
;; field name: TLC may reorder fields and wrap records over several lines.
(fn hex [s]
  (pick-values 1 (s:gsub "." #(string.format "%02X" (string.byte $)))))
(fn field [name] (.. "f" (hex name)))
(fn literal [v t]
  (if (= t.kind :option) (if (= nil v) "<<>>" (.. "<<" (literal v t.of) ">>"))
      (= t.kind :bool) (if v "TRUE" "FALSE")
      (= t.kind :int) (tostring v)
      (.. "\"x" (hex v) "\"")))

(fn state-key [m state]
  (runner.view (collect [_ f (ipairs m.state)]
                 (field f.name) (literal (. state f.name) f.type))))

(fn domains [m d]
  (let [lines [(.. "ASSUME Len(Params) = " (length d.params))
               (.. "ASSUME Len(Inputs) = " (length d.inputs))]
        variants (collect [_ v (ipairs m.inputs)] v.kind v.fields)]
    (each [k args (ipairs d.params)]
      (let [vals (icollect [i p (ipairs m.params)] (literal (. args i) p.type))]
        (table.insert lines (.. "ASSUME Params[" k "] = <<" (table.concat vals ", ") ">>"))))
    (each [k input (ipairs d.inputs)]
      (let [row (.. "Inputs[" k "].")]
        (table.insert lines (.. "ASSUME " row "tag = \"x" (hex input.type) "\""))
        (each [_ f (ipairs (. variants input.type))]
          (table.insert lines (.. "ASSUME " row (field f.name) " = " (literal (. input f.name) f.type))))))
    (table.concat lines "\n")))

(fn edge [pre k action post]
  (.. (if pre (runner.view pre) "init") " #" k " " action " -> " (runner.view post)))

(fn graph [file known log]
  (let [nodes {} links [] actual {}
        (generated distinct) (log:match "(%d+) states generated, (%d+) distinct states found, 0 states left on queue")]
    (assert (and distinct (log:find "No error has been found") (log:find "Finished in")) log)
    (var total 0)
    (var roots 0)
    (each [line (io.lines file)]
      (let [(a b) (line:match "^(%-?%d+) %-> (%-?%d+)")
            id (line:match "^(%-?%d+) %[label=")]
        (if a (table.insert links [a b])
            id
            (let [clean (-> line (string.gsub "\\n" "") (string.gsub "\\\"" "\"") (string.gsub "%s+" ""))
                  rec (assert (clean:match "s=%[(.-)%]") line)
                  fields (collect [name v (rec:gmatch "(f%x+)|%->([^,]+)")] name v)
                  state (assert (. known (runner.view fields)) (.. "unknown TLC state " line))
                  k (assert (tonumber (clean:match "choice=(%d+)")) line)
                  action (assert (clean:match "taken=\"([%w%-]+)\"") line)]
              (assert (not (. nodes id)) (.. "duplicate TLC node " id))
              (set total (+ total 1))
              (tset nodes id {: state : k : action})
              (when (line:find "style = filled")
                (set roots (+ roots 1))
                (tset actual (edge nil k action state) true))))))
    (assert (and (= total (tonumber distinct)) (= (+ roots (length links)) (tonumber generated)))
            (.. "incomplete DOT: " total " nodes, " roots " roots, " (length links) " edges\n" log))
    (each [_ [a b] (ipairs links)]
      (let [{: state : k : action} (assert (. nodes b))
            src (assert (. nodes a))]
        (tset actual (edge src.state k action state) true)))
    actual))

(fn compare [ctx known expected body ?direction ?witness]
  (ctx.write "Machine.tla" body)
  (let [name (or ?direction :baseline)
        log (ctx.run (.. "tlc -workers 1 -deadlock -dump dot " name " Machine"))
        actual (graph (.. ctx.work "/" name ".dot") known log)]
    (var count 0)
    (each [_ [direction left right] (ipairs [[:missing expected actual] [:extra actual expected]])]
      (each [key (pairs left)]
        (when (not (. right key))
          (assert (and (= direction ?direction) (= key ?witness)) (.. direction " " key))
          (set count (+ count 1)))))
    (assert (= count (if ?direction 1 0)) "unexpected number of edge differences")))

;; Perturb only Next at one initialization and one input. Other choices
;; still reach the same states. Counts of reachable states alone cannot
;; detect either change. The extra decision uses the fallback successor.
(fn controls [ctx known expected tagged]
  (let [{: m : d : roots} ctx
        turn (= m.name :turn-policy)
        args (. d.params 1)
        params (table.concat (icollect [i p (ipairs m.params)]
                               (.. p.name "=" (runner.view (. args i)))) ", ")
        machine (interp.load m)
        start (interp.initial machine args)
        condition (table.concat (icollect [_ f (ipairs m.state)]
                                  (.. "s." (field f.name) " = " (literal (. start f.name) f.type))) " /\\ ")
        accept "Accept(Inputs[k])"]
    (assert (not (runner.first-difference :init (. roots 1) start)))
    (fn control [direction input action post]
      (let [k (assert (accumulate [idx nil i v (ipairs d.inputs) &until idx]
                        (when (not (runner.first-difference :input input v)) i)))
            missing (= direction :missing)
            decision (interp.backend.transition machine start input)
            target (.. "(k = " k " /\\ " condition ")")
            change (.. "(" accept (if missing " /\\ ~" " \\/ ") target ")")
            witness (edge start k action post)]
        (assert (not decision.malformed) decision.malformed)
        (if missing
            (assert (and (. expected witness) (= decision.action action)
                         (not (runner.first-difference :post post decision.successor))))
            (assert (and decision.disabled? decision.raised (not decision.successor))))
        (compare ctx known expected (edit tagged accept change) direction witness)
        (print "TLC control" direction witness "replay init #1" params
               "input" (runner.view input))))
    (if turn
        (do
          (control :missing {:type :reply :stop :stop :calls? false :steered? false}
                   :reply-poll {:phase :poll :remaining 0 :disabled? false :refusals 0})
          (control :extra {:type :settled} :none start))
        (do
          (control :missing {:type :add :by 1}
                   :add-to-limit {:count 1 :limit 1 :mode :stopped :note :limit})
          (control :extra {:type :add :by 0} :none start)))))

(fn M.check [ctx model cfg]
  (let [{: m : d : roots : rows : result} ctx
        known {}
        expected {}
        guards (table.concat (icollect [i a (ipairs m.actions)]
                               (.. "IF Guard" i "(Inputs[k]) THEN \"" a.name "\" ELSE ")) "")
        tagged (-> model
                   (edit "VARIABLES s, choice" "VARIABLES s, choice, taken")
                   (edit "choice = k" "taken = \"init\" /\\ choice = k")
                   (edit "choice' = k" (.. "taken' = (" guards "\"none\") /\\ choice' = k"))
                   (edit "====" (.. (domains m d) "\n====")))]
    (each [k state (ipairs roots)] (tset expected (edge nil k :init state) true))
    (each [_ row (ipairs rows)]
      (tset known (state-key m row.pre) row.pre)
      (each [k r (ipairs row.decisions)]
        (when r.post (tset expected (edge row.pre k r.action r.post) true))))
    (ctx.write "Machine.cfg" (edit cfg "VIEW Projection" ""))
    (compare ctx known expected tagged)
    (print "TLC matched" result.tuples "initializations," result.initials "roots and" result.edges "edges")
    (controls ctx known expected tagged)))

M

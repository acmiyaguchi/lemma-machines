;; Evaluate the generated Quint transition relation to a fixed point. A single
;; run checks a state-independent claim about sets, not a sampled state count.
(local fennel (require :fennel))
(set fennel.path (.. "./hosts/fennel/src/?.fnl;./?.fnl;./scripts/?.fnl;" fennel.path))
(local proc (require :verification.lib.proc))
(local discovery (require :verification.machines.discovery))
(local quint (require :verification.quint.quint))
(local domain (require :verification.domains.domain))
(local interp (require :verification.reference.interpreter))
(local explorer (require :verification.exploration.explorer))

(fn claim [m bounds d count]
  (let [roots (icollect [_ args (ipairs d.params)]
                (let [suffix (if (= args.n 0) ""
                                 (.. "(" (table.concat (quint.param-literals m args) ", ") ")"))]
                  (.. "(if (initOk" suffix ") Set(initial" suffix ") else Set())")))
        lines [(string.sub (quint.model m bounds) 1 -2)
               (.. "  pure val layer0 = Set(" (table.concat roots ", ") ").flatten()")
               "  pure def expand(xs: Set[State]): Set[State] = xs.union(xs.map(x => INPUTS.filter(y => accepts(x, y)).map(y => successor(x, y))).flatten())"]]
    (for [i 1 bounds.steps]
      (table.insert lines (.. "  pure val layer" i " = expand(layer" (- i 1) ")")))
    (table.insert lines (.. "  val sameCount = layer" bounds.steps ".size() == " count
                            " and expand(layer" bounds.steps ") == layer" bounds.steps "\n}"))
    (table.concat lines "\n")))

(each [_ dir (ipairs (if (> (length arg) 0) arg (discovery.suites)))]
  (let [path (.. dir "/machine.fnl")
        m (assert (interp.parse (proc.read path) path))
        bounds (fennel.dofile (.. dir "/domain.fnl"))
        d (domain.build m bounds)
        native (explorer.search m d)
        work (proc.mktemp-dir :lemma-counts)
        file (.. work "/model.qnt")]
    (assert native.complete?)
    (assert (not= work ""))
    (with-open [out (assert (io.open file :w))]
      (out:write (claim m bounds d native.states)))
    (let [ok (proc.ok? (.. "quint run --max-samples=1 --max-steps=1 --invariant=sameCount "
                           (proc.q file)))]
      (proc.rm-rf work)
      (assert ok (.. dir " failed fixed-point comparison"))
      (print (.. dir " Quint fixed point = " native.states " states")))))

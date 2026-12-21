;; Compare the exhaustive native relation with two temporary model exports.
;; With no IR argument use the tutorial. Turn takes a checked TypeScript export.
(local fennel (require :fennel))
(set fennel.path (.. "./hosts/fennel/src/?.fnl;./?.fnl;./scripts/?.fnl;" fennel.path))
(set fennel.macro-path (.. "./hosts/fennel/src/?.fnl;" fennel.macro-path))
(local explorer (require :verification.exploration.explorer))
(local interp (require :verification.reference.interpreter))
(local runner (require :verification.fixtures.runner))
(local ir (require :lemma-machines.ir))
(local wire (require :lemma-machines.wire))
(local domain (require :verification.domains.domain))
(local tla (require :verification.tla.tla))
(local proc (require :verification.lib.proc))
(local work (assert (. arg 1)))
(local export (. arg 2))
(local dir (if export "examples/turn/" "examples/counter/"))
(local filename (.. dir "machine.fnl"))
(local text (runner.read-file filename))
(local native (assert (interp.parse text filename)))
(local m (if export (wire.read :ir (runner.read-file export)) native))
(when export
  (assert (= (wire.write :ir (ir.strip-locations native))
             (wire.write :ir (ir.strip-locations m))) "turn export differs from native IR"))
(local bounds (fennel.dofile (.. dir "domain.fnl")))
(local d (domain.build native bounds))
(local (model cfg) (tla.model m bounds))

(fn write [name body]
  (with-open [f (assert (io.open (.. work "/" name) :w))] (f:write body)))

(fn run [cmd]
  (let [(ok why status) (os.execute (.. "cd " (proc.q work) " && timeout 300 " cmd " >log 2>&1"))
        log (runner.read-file (.. work "/log"))]
    (assert ok (.. cmd " " why " " (tostring status) "\n" (proc.tail log 30)))
    log))

;; Retain each parameter choice before merging roots and every input choice
;; before dropping disabled edges for TLC. The interpreter and compiled Lua
;; must agree on each complete observation before the explorer calls us.
(local roots [])
(local rows [])
(fn observe [pre k r]
  (if pre
      (do
        (when (= k 1) (table.insert rows {: pre :decisions []}))
        (let [row (. rows (length rows))]
          (assert (and (rawequal row.pre pre) (= k (+ (length row.decisions) 1))))
          (table.insert row.decisions {:action r.action :post r.successor})))
      (do
        (assert (= k (+ (length roots) 1)))
        (assert r.state r.raised)
        (table.insert roots r.state))))

(local result (explorer.validate {: filename : text} m d nil observe))
(local counts (if export
                  {:tuples 9 :initials 6 :states 53 :queries 2279 :disabled 1935 :edges 344}
                  {:tuples 3 :initials 3 :states 21 :queries 168 :disabled 117 :edges 51}))
(assert result.complete? (runner.view result))
(each [key n (pairs counts)] (assert (= n (. result key)) (runner.view result)))
(assert (and (= result.tuples (length roots) (length d.params)) (= result.states (length rows))))
(each [_ row (ipairs rows)] (assert (= (length d.inputs) (length row.decisions))))
(print m.name "native relation" (runner.view result))

(local context {: m : d : roots : rows : result : work : write : run})
((. (require :verification.correspondence.quint-relation) :check) context bounds)
((. (require :verification.correspondence.tlc-relation) :check) context model cfg)

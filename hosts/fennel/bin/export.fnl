;; Export exactly one trusted declaration as canonical v1 data, without eval.
(local f (require :fennel))
(local script (assert (. arg 0)))
(local root (or (script:match "^(.*)/hosts/fennel/bin/export%.fnl$") "."))
(set f.path (.. root "/hosts/fennel/src/?.fnl;" f.path))
(local ir (require :lemma-machines.ir))
(local wire (require :lemma-machines.wire))

(fn export [filename]
  (assert filename "usage: fennel verification/machines/export.fnl machine.fnl")
  (with-open [input (assert (io.open filename :r))]
    (let [checker (ir.new {:sym? f.sym? :list? f.list? :sequence? f.sequence?})]
      (var machine nil)
      (each [ok form (f.parser (input:read :*a) filename)]
        (assert ok (tostring form))
        (when (and (f.list? form) (= :defmachine (tostring (. form 1))))
          (assert (not machine) "multiple machine declarations")
          (set machine (checker.elaborate-form form))))
      (assert machine "missing machine declaration")
      (wire.write :ir machine))))

(let [(ok result) (pcall export (. arg 1))]
  (if ok (io.write result)
      (do (io.stderr:write (tostring result) "\n") (os.exit 1))))

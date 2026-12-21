;; Export exactly one trusted declaration as canonical v1 data, without eval.
;; With --expand, print it as source with every on, choose and let rewritten.
(local f (require :fennel))
(local script (assert (. arg 0)))
(local root (or (script:match "^(.*)/hosts/fennel/bin/export%.fnl$") "."))
(set f.path (.. root "/hosts/fennel/src/?.fnl;" f.path))
(local ir (require :lemma-machines.ir))
(local wire (require :lemma-machines.wire))

(fn export [filename write]
  (assert filename "usage: fennel hosts/fennel/bin/export.fnl [--expand] machine.fnl")
  (with-open [input (assert (io.open filename :r))]
    (let [checker (ir.new {:sym? f.sym? :list? f.list? :sequence? f.sequence?})]
      (var machine nil)
      (each [ok form (f.parser (input:read :*a) filename)]
        (assert ok (tostring form))
        (when (and (f.list? form) (= :defmachine (tostring (. form 1))))
          (assert (not machine) "multiple machine declarations")
          (set machine (checker.elaborate-form form))))
      (assert machine "missing machine declaration")
      (write machine))))

(let [expand? (= :--expand (. arg 1))
      write (if expand? (. (require :lemma-machines.expand) :machine) #(wire.write :ir $1))
      (ok result) (pcall export (. arg (if expand? 2 1)) write)]
  (if ok (io.write result)
      (do (io.stderr:write (tostring result) "\n") (os.exit 1))))

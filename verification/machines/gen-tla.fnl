;; Write the reachability and induction models to an existing scratch directory.
(local fennel (require :fennel))
(set fennel.path (.. "./hosts/fennel/src/?.fnl;./?.fnl;" fennel.path))
(local checked (require :verification.reference.checked))
(local runner (require :verification.fixtures.runner))
(local tla (require :verification.tla.tla))

(let [[filename domain out] arg
      _ (assert out "usage: gen-tla.fnl machine.fnl domain.fnl scratch-dir")
      m (assert (checked.parse (runner.read-file filename) filename))
      (model cfg d) (tla.model m (fennel.dofile domain))]
  (each [name text (pairs {:Machine.tla model :Machine.cfg cfg
                            :Induction.cfg (cfg:gsub "INIT Init" "INIT Induction")})]
    (with-open [f (assert (io.open (.. out "/" name) :w))]
      (f:write text)))
  (print (.. m.name ": " d.size " candidate states, " (length d.inputs) " inputs")))

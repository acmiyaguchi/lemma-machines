;; Write the reachability and induction models to an existing scratch directory.
(local fennel (require :fennel))
(set fennel.path (.. "./src/?.fnl;./?.fnl;" fennel.path))
(local interp (require :spec.machines.interpreter))
(local runner (require :spec.machines.fixtures.runner))
(local tla (require :lemma-machines.tla))

(let [[filename domain out] arg
      _ (assert out "usage: gen-tla.fnl machine.fnl domain.fnl scratch-dir")
      m (assert (interp.parse (runner.read-file filename) filename))
      (model cfg d) (tla.model m (fennel.dofile domain))]
  (each [name text (pairs {:Machine.tla model :Machine.cfg cfg
                            :Induction.cfg (cfg:gsub "INIT Init" "INIT Induction")})]
    (with-open [f (assert (io.open (.. out "/" name) :w))]
      (f:write text)))
  (print (.. m.name ": " d.size " candidate states, " (length d.inputs) " inputs")))

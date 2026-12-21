;; Check the independent steering contract across the finite turn exploration.
(local runner (require :spec.machines.fixtures.runner))
(local space (require :spec.machines.turn.space))
(local contract (require :spec.machines.turn.contract))
(local M {})

(fn M.run []
  (let [source :spec/machines/turn/machine.fnl
        src {:text (runner.read-file source) :filename source}
        initials (space.initials [1 2 3 7] [:nil :none :auto :required])
        inputs (space.inputs)]
    (each [_ name (ipairs [:compiled :interpreter])]
      (let [observed (contract.observe (. runner.backends name) src initials inputs)
            result (contract.check observed)]
        (assert (> result.applicable 0) "steering contract has no applicable transitions")
        (assert (> (length result.witnesses) 0) "steering contract has no reset witness")
        (assert (= (length result.violations) 0) "steering contract violated")
        (print (string.format "turn %s: %d transitions, %d applicable, %d reset witnesses"
                              name (length observed) result.applicable (length result.witnesses)))))))

M

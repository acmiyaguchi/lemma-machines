;; Generate a self-contained Fennel expression from a defmachine form.
;; Only the generator requires lemma-machines; the resulting module does not.
(local fennel (require :fennel))
(local ir (require :lemma-machines.ir))
(local emitter (require :lemma-machines.fennel))
(local M {})

(fn M.generate [form ?helpers]
  "Return a standalone Fennel module with initial, step and selected helpers."
  (let [checker (ir.new {:sym? fennel.sym? :list? fennel.list?
                         :sequence? fennel.sequence?})
        machine (checker.elaborate-form form)
        helpers (or ?helpers [])]
    (each [_ name (ipairs helpers)]
      (when (or (= name :initial) (= name :step) (= name :name)
                (= name :enabled) (= name :actions) (= name :step-with-action))
        (error (.. machine.name ": reserved export " (tostring name)) 0)))
    (var n 0)
    (let [builders {:sym fennel.sym :list fennel.list :sequence fennel.sequence
                    :exports helpers :standalone true
                    :sym? fennel.sym? :list? fennel.list?
                    :name (fn [base]
                            (set n (+ n 1))
                            (fennel.sym (.. "__lm_" base "_" n)))}]
      (.. (table.concat (icollect [_ form (ipairs (emitter.module machine builders))]
                          (fennel.view form)) "\n\n") "\n"))))

M

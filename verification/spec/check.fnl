;; Run the companion checks independently and optionally compare verdicts to TLC.
(local f (require :fennel))
(local parse (require :verification.spec.parse))
(local checked (require :verification.reference.checked))
(local graph (require :verification.spec.graph))
(local safety (require :verification.spec.safety))
(local temporal (require :verification.spec.temporal))
(local M {})

(fn M.run [src companion ?tlc]
  (let [count (if src.machine 1
                  (accumulate [n 0 _ x (f.parser src.text src.filename)]
                    (if (and (f.list? x) (= :defmachine (tostring (. x 1)))) (+ n 1) n)))
        _ (assert (= 1 count) (.. src.filename ": expected exactly one defmachine"))
        m (checked.load src)
        jobs (parse.parse m companion.text companion.filename)
        results []]
    (each [_ job (ipairs jobs)]
      (let [g (graph.build src m job.env)
            missing (temporal.infeasible g)]
        (each [_ declaration (ipairs job.properties)]
          (let [(view property) (safety.lower g declaration)
                result (temporal.check view property)]
            (set result.environment job.env.name)
            (set result.missing missing)
            (set result.roots (length g.roots))
            (set result.states (length g.nodes))
            (when ?tlc
              (local tla (require :verification.tla.progress))
              (set result.tlc (tla.run (tla.model view nil property)))
              (assert (= (not result.hit) result.tlc)
                      (.. job.env.name "/" property.name ": native and TLC disagree")))
            (table.insert results result)))))
    results))

M

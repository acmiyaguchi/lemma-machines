;; The shipped batch policy against a closed system of it and its runtime.
(local fennel (require :fennel))
(local domain (require :verification.domains.domain))
(local explorer (require :verification.exploration.explorer))
(local interp (require :verification.reference.interpreter))
(local mutants (require :verification.lib.mutants))
(local refinement (require :verification.correspondence.refinement))
(local runner (require :verification.fixtures.runner))
(local DIR "examples/batch/")
(local bounds (fennel.dofile (.. DIR "domain.fnl")))
(local spec (fennel.dofile (.. DIR "refine.fnl")))
(fn source [name ?from ?to]
  (let [text (runner.read-file (.. DIR name))]
    {:filename (.. DIR name) :text (if ?from (mutants.replace-once text ?from ?to) text)}))
;; Two tasks are enough for every planted fault.
(local small (collect [k v (pairs bounds)] k v))
(set small.params {:n [1 2] :cap [1 2]})
(fn search [src b]
  (let [m (assert (interp.parse src.text src.filename))]
    (explorer.search m (domain.build m b))))

(describe "batch policy"
  (fn []
    (local graph (refinement.relation (source "system.fnl") small))
    (it "takes every step of the checked system"
      (fn []
        (let [r (refinement.embed (refinement.relation (source "system.fnl") bounds)
                                  (source "policy.fnl") spec)]
          (assert.is_nil r.failure)
          (assert.are.equal 6476 r.visible)
          (assert.are.equal 936 r.hidden))))
    (it "keeps every law in all reachable states"
      (fn []
        (let [r (search (source "system.fnl") bounds)]
          (assert.is_true r.complete? r.name)
          (assert.are.equal 5014 r.states))))
    (it "is refuted when the shipped policy departs from the system"
      (fn []
        (each [_ [from to] (ipairs
            [["(< active state.cap)" "(<= active state.cap)"]
             ["(max last task)" "task"]
             ["(= state.completed state.n) :commit" "false :commit"]
             ["{:phase :cancel :unwind input.unwind}" "{:phase :cancel}"]
             [": cap :next 1" ": cap :next 2"]
             ["(action yielded :yielded (= state.phase :yield)" "(action yielded :yielded false"]])]
          (let [r (refinement.embed graph (source "policy.fnl" from to) spec)]
            (assert.is_string r.failure from)
            (assert.is_string r.trace from)))))
    (it "breaks a law when the design itself is wrong"
      (fn []
        (each [_ [from to law] (ipairs
            [["(if (or (= outcome :suspended) (= outcome :cancelled)) last (max last task))"
              "(if (= outcome :ok) (max last task) last)" :keeps-finished]
             ["(and (< active state.cap) (<= next state.n)) :launch" "(<= next state.n) :launch" :cap-respected]
             ["(some? state.unwind) :cancel" "false :cancel" :no-yield-unwound]])]
          (let [r (search (source "system.fnl" from to) small)]
            (assert.are.equal law r.name from)))))))

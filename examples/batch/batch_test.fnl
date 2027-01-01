;; The shipped batch policy, checked with its block. Each planted fault must
;; break a law or a companion property.
(local fennel (require :fennel))
(local check (require :verification.spec.check))
(local checked (require :verification.reference.checked))
(local domain (require :verification.domains.domain))
(local explorer (require :verification.exploration.explorer))
(local mutants (require :verification.lib.mutants))
(local runner (require :verification.fixtures.runner))
(local DIR "examples/batch/")
(local bounds (fennel.dofile (.. DIR "domain.fnl")))
(fn source [name ?from ?to]
  (let [text (runner.read-file (.. DIR name))]
    {:filename (.. DIR name) :text (if ?from (mutants.replace-once text ?from ?to) text)}))
;; Two tasks are enough for every planted fault.
(local small (collect [k v (pairs bounds)] k v))
(set small.params {:n [1 2] :cap [1 2]})
(fn search [src b]
  (let [m (assert (checked.parse src.text src.filename))]
    (explorer.search m (domain.build m b))))

(describe "batch policy"
  (fn []
    (it "keeps every law in all reachable states"
      (fn []
        (let [r (search (source "policy.fnl") bounds)]
          (assert.is_true r.complete? r.name)
          (assert.are.equal 5014 r.states))))
    (it "breaks a law when a decision is wrong"
      (fn []
        (each [_ [from to law] (ipairs
            [["(< active state.cap)" "(<= active state.cap)" :cap-respected]
             ["(max last task)" "task" :keeps-finished]
             ["(if (or (= outcome :suspended) (= outcome :cancelled)) last (max last task))"
              "(if (= outcome :ok) (max last task) last)" :keeps-finished]
             [": cap :next 1" ": cap :next 2" :launch-order]
             ["{:phase :cancel :unwind input.unwind}" "{:phase :cancel}" :unwind-first]
             ["{:phase :cancel :unwind input.unwind}" "{:phase :commit :unwind input.unwind}" :children-settled]
             ["(some? state.unwind) :cancel" "false :cancel" :no-yield-unwound]
             ["(= unwind :cancel) :cancelled" "(= unwind :error) :cancelled" :answer-is-its-own-ending]])]
          (let [r (search (source "policy.fnl" from to) small)]
            (assert.are.equal law r.name from)))))
    (it "breaks a property when a run cannot finish"
      (fn []
        (let [text (string.gsub (. (source "verify.fnl") :text) "%(parameters [^\n]+"
                                "(parameters {:n (range 1 2) :cap (range 1 2)})")]
          (each [_ [from to property] (ipairs
              [["(= state.completed state.n) :commit" "false :commit" :finished-run-never-yields]
               ["(= state.phase :cancel) :commit" "(= state.phase :cancel) :resume" :cancelling-finishes]])]
            (let [src (source "policy.fnl" from to)]
              (assert.is_true (. (search src small) :complete?) from)
              (assert.are.same [property]
                (icollect [_ r (ipairs (check.run src {:filename "verify.fnl" : text}))]
                  (when r.hit r.name))))))))))

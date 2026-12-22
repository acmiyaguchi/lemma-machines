;; The README's machine is the budget example, and its checker output is real.
(local fennel (require :fennel))
(local domain (require :verification.domains.domain))
(local explorer (require :verification.exploration.explorer))
(local interp (require :verification.reference.interpreter))
(local mutants (require :verification.lib.mutants))
(local runner (require :verification.fixtures.runner))
(local README (runner.read-file "README.md"))
(local TEXT (runner.read-file "examples/budget/policy.fnl"))

(fn search [text]
  (let [m (assert (interp.parse text "policy.fnl"))]
    (explorer.search m (domain.build m (fennel.dofile "examples/budget/domain.fnl")))))

(describe "README"
  (fn []
    (it "shows the budget policy"
      (fn []
        (let [shown (string.match README "```fennel\n(.-)```")]
          (assert.is_truthy (string.find TEXT shown 1 true)))))
    (it "reports what the checker finds"
      (fn []
        (let [good (search TEXT)
              fault " (<= input.cost state.left)"
              bad (search (mutants.replace-once TEXT fault ""))]
          (assert.is_true good.complete?)
          (assert.is_truthy (string.find README (.. "PASS budget: " good.states " reachable") 1 true))
          (assert.are.equal :never-overspent bad.name)
          (assert.are.equal 2 (length bad.path))
          (assert.are.equal -1 (. bad.path 2 :state :left))
          (assert.is_truthy (string.find README (.. "FAIL budget: " bad.states " reachable") 1 true)))))))

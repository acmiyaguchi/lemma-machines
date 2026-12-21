;; Safety checks must observe the actual selected action, including self-loops.
(local check (require :verification.spec.check))
(local runner (require :verification.fixtures.runner))
(local wire (require :lemma-machines.wire))
(local tlc (= "1" (os.getenv :SPEC_TLC)))

(fn read [filename] {: filename :text (runner.read-file filename)})
(fn run [machine spec]
  (check.run {:filename "example.fnl"
              :text (.. "(import-macros {: defmachine} :lemma-machines.macros)" machine)}
             {:filename "companion.fnl" :text spec} tlc))

(describe "transition and terminal properties"
  (fn []
    (it "rejects a steering defect even though the machine invariants still hold"
      (fn []
        (let [src (read "examples/turn/machine.fnl")
              spec (read "examples/turn/verify.fnl")
              [rule terminal] (check.run src spec tlc)]
          (assert.same [] rule.vacuous)
          (assert.is_nil rule.hit)
          (assert.is_nil terminal.hit)
          (set src.text (src.text:gsub "%(if steered%? 0 refusals%)" "refusals"))
          (let [[bad] (check.run src spec tlc)
                events (. (wire.read :trace bad.hit.trace) :events)]
            (assert.are.equal :reply-poll (. events (+ bad.hit.violation 1) :action))))))
    (it "checks each incoming edge separately and reports missing coverage"
      (fn []
        (let [[bad missing]
              (run "(defmachine same (state {:x int}) (init [] {:x 0})
                      (input :go {:left bool})
                      (action a :go input.left {}) (action b :go (not input.left) {}))"
                   "(defenvironment e (domain {:x (range 0 0)}))
                    (defproperty bad (on :go true (= action :a)))
                    (defproperty missing (on :go (> pre.x 0) false))
                    (verify same (under e) (check bad missing))")]
          (assert.are.equal 1 bad.hit.violation)
          (assert.is_nil missing.hit)
          (assert.are.equal 1 (length missing.vacuous)))))
    (it "identifies a stuck state even when the only input exists in the domain"
      (fn []
        (let [[stuck allowed]
              (run "(defmachine halt (state {:done bool}) (init [] {:done false})
                      (input :go) (action finish :go (not state.done) {:done true}))"
                   "(defenvironment e)
                    (defproperty stuck (terminal false))
                    (defproperty allowed (terminal state.done))
                    (verify halt (under e) (check stuck allowed))")]
          (assert.are.equal 1 stuck.hit.violation)
          (assert.is_true stuck.hit.terminal)
          (assert.is_nil allowed.hit))))
    (it "rejects a precondition that filters out the very outcome under test"
      (fn []
        (assert.has_error
          #(run "(defmachine halt (state {:done bool}) (init [] {:done false})
                   (input :go) (action finish :go true {:done true}))"
                "(defenvironment e) (defproperty p (on :go post.done true))
                 (verify halt (under e) (check p))"))))))

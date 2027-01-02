;; Handwritten observations anchor the shared checked-IR translation.
(local checked (require :verification.reference.checked))
(local interp (require :verification.reference.interpreter))
(local runner (require :verification.fixtures.runner))
(local m (assert (checked.parse (runner.read-file "examples/batch/policy.fnl") "batch")))
(local h (interp.load m))

(fn expect [state expected]
  (each [k v (pairs expected)] (assert.are.equal v (. state k) k)))
(fn step [state input action expected]
  (let [r (interp.backend.transition h state input)]
    (assert.are.equal action r.action)
    (assert.is_not_nil r.successor)
    (expect r.successor expected)
    r.successor))

(describe "batch correspondence witnesses"
  (fn []
    (it "withholds out-of-order resumes and settles a completed run"
      (fn []
        (var s (interp.initial h [2 1]))
        (set s (step s {:type :launched :outcome :suspended} :launched
                     {:phase :resume :task1 :running :active 1}))
        (assert.are.equal 0 (length (interp.enabled h s {:type :resumed :index 2 :outcome :ok})))
        (assert.are.equal 0 (length (interp.enabled h s {:type :round})))
        (set s (step s {:type :resumed :index 1 :outcome :ok} :resumed-ended
                     {:task1 :ok :last 1 :completed 1}))
        (set s (step s {:type :round} :round {:phase :yield :cursor 0}))
        (set s (step s {:type :yielded} :yielded {:phase :launch}))
        (set s (step s {:type :launched :outcome :failed} :launched
                     {:phase :commit :last 2 :task2 :failed}))
        (step s {:type :commit} :commit {:done? true :answer1 :result :answer2 :failure})))
    (it "withholds the second of two running children until the first resumes"
      (fn []
        (var s (interp.initial h [2 2]))
        (set s (step s {:type :launched :outcome :suspended} :launched {:phase :launch :task1 :running}))
        (set s (step s {:type :launched :outcome :suspended} :launched {:phase :resume :task2 :running}))
        (assert.are.equal 0 (length (interp.enabled h s {:type :resumed :index 2 :outcome :ok})))
        (set s (step s {:type :resumed :index 1 :outcome :suspended} :resumed-suspended {:cursor 1}))
        (step s {:type :resumed :index 2 :outcome :ok} :resumed-ended {:task2 :ok :cursor 2})))
    (it "records cancellation and settles only the completed prefix"
      (fn []
        (var s (interp.initial h [2 1]))
        (set s (step s {:type :launched :outcome :suspended} :launched {:phase :resume}))
        (set s (step s {:type :resumed :index 1 :outcome :suspended} :resumed-suspended {:cursor 1}))
        (set s (step s {:type :round} :round {:phase :yield}))
        (set s (step s {:type :unwound :unwind :cancel} :unwound {:phase :cancel :first-unwind :cancel}))
        (set s (step s {:type :resumed :index 1 :outcome :ok} :resumed-ended
                     {:task1 :ok :last 1}))
        (set s (step s {:type :round} :round {:phase :commit}))
        (set s (step s {:type :commit} :commit {:done? true :answer1 :result}))
        (assert.is_nil s.answer2)))))

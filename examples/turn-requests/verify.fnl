;; What the host is asked to do, stated from the state after each step.
(defenvironment bounded
  (parameters {:limit (range 1 3) :tool-choice [:none :auto]})
  (domain {:remaining (range 0 3) :refusals (range 0 2) :error ["probe"]})
  (inputs {:error ["probe"]}))

(defproperty tools-run-exactly-when-executing
  (on :reply true
      (= (emitted :run-tools) (if (= post.phase :execute) 1 0))))

(defproperty settling-continues-or-finishes
  (on :settled true
      (and (= (emitted :request-reply) (if (= post.phase :request) 1 0))
           (= (emitted :finish) (if (= post.phase :failed) 1 0)))))

(verify turn-requests (under bounded)
  (check tools-run-exactly-when-executing settling-continues-or-finishes))

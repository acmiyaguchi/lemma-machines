;; Independent steering rule and the two allowed terminal phases.
(defenvironment bounded
  (parameters {:limit (range 1 3) :tool-choice [:none :auto]})
  (domain {:remaining (range 0 3) :refusals (range 0 2) :error ["probe"]})
  (inputs {:error ["probe"]}))

(defproperty steering-clears-refusals
  (on :reply
      (and (= pre.phase :request) input.steered? (not= input.stop :error)
           (or (not input.calls?) (= input.stop :aborted)))
      (and (= action :reply-poll) (= post.phase :poll)
           (= post.refusals 0) (= post.remaining (- pre.remaining 1))
           (= post.disabled? pre.disabled?) (= post.cap? pre.cap?)
           (= post.error pre.error))))

(defproperty expected-terminal
  (terminal (or (= state.phase :done) (= state.phase :failed))))

(verify turn-policy (under bounded) (check steering-clears-refusals expected-terminal))

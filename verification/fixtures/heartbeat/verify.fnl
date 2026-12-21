(defenvironment bounded
  (parameters {:rate (range 1 2)})
  (domain {:rate (range 1 2)}))
(defproperty beats-twice (on :tick true (and (= (emitted :beat) 2) (= post.rate pre.rate))))
(defproperty pause-is-silent (on :pause true (= (emitted :beat) 0)))
(verify heartbeat (under bounded) (check beats-twice pause-is-silent))

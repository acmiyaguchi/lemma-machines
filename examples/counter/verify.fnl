;; Every counting phase ends. A stop can beat an add, so hitting the cap
;; itself is not required. The stopped phase can only end with reset.
(defenvironment tutorial
  (parameters {:limit (range 1 3)})
  (domain {:count (range 0 3) :limit (range 1 3) :note ["manual"]})
  (inputs {:by (range 0 4) :why ["manual"]}))

(defproperty bounded
  (always (>= (room state.count state.limit) 0)))

(defproperty responds
  (leads-to (= state.mode :counting) (= state.mode :stopped)))

(defproperty resets
  (always (eventually (= state.count 0))))

(verify capped-counter (under tutorial) (check bounded responds resets))

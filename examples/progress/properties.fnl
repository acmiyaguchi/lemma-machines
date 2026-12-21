;; The unrestricted eventuality is an intentional counterexample.
(defenvironment unrestricted
  (parameters {:limit (range 1 3)})
  (domain {:count (range 0 3) :limit (range 1 3)}))

(defenvironment counting
  (parameters {:limit (range 1 3)})
  (domain {:count (range 0 3) :limit (range 1 3)})
  (weak-fair :increment))

(defproperty bounded
  (always (<= state.count state.limit)))

(defproperty reaches-limit
  (eventually (= state.count state.limit)))

(defproperty stays-finished
  (eventually (always (= state.count state.limit))))

(verify counter (under unrestricted) (check bounded reaches-limit))
(verify counter (under counting) (check bounded reaches-limit stays-finished))

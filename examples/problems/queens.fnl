;; One input per column. A step places the next row's queen in that column.
(import-macros {: defmachine} :lemma-machines.macros)
(defmachine queens
  (const n 4)
  (state {:row int :q (array n int)})
  (for [c 1 n] (input [:col c]))
  (init [] {:row 0 :q 0})
  (for [c 1 n]
    (action [:place c] [:col c]
      (and (< state.row n)
           (for [p 1 n]
             (let [taken (at state.q p)
                   apart (- (+ state.row 1) p)]
               (or (> p state.row)
                   (and (not= taken c) (not= taken (+ c apart)) (not= taken (- c apart)))))))
      {:row (+ state.row 1) :q (put state.q (+ state.row 1) c)})))

;; Generate a bounded Hy declaration by enumerating signed diagonal offsets.
(import lemma.frontend [parse])

(defn build [n [mutant False]]
  (when (not (in n [4 8])) (raise (ValueError "expected 4 or 8")))
  (setv cols (range 1 (+ n 1))
        fields (.join " " (gfor r cols f":q{r} int"))
        empty (.join " " (gfor r cols f":q{r} 0"))
        forms [(+ f"(defmachine queens{n} (state " "{:row int " fields "})"
                  " (init [] {:row 0 " empty "})")])
  (for [c cols] (.append forms (+ f"(input :col{c} " "{})")))
  (for [r cols c cols]
    (setv tests [f"(= state.row {(- r 1)})"])
    (for [prev (range 1 r)
          slope (if mutant [0 1] [0 1 -1])]
      (setv blocked (+ c (* slope (- r prev))))
      (when (<= 1 blocked n)
        (.append tests f"(not= state.q{prev} {blocked})")))
    (setv guard (if (= 1 (len tests)) (get tests 0) (+ "(and " (.join " " tests) ")")))
    (.append forms (+ f"(action place{r}-{c} :col{c} {guard} " "{"
                      f":row {r} :q{r} {c}" "})")))
  (parse (+ (.join "\n" forms) ")") f"queens{n}.hy"))

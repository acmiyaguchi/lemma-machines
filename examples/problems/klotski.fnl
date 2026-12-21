;; Ten rectangles on a board of four by five, moved one cell at a time. Piece 1
;; is two by two, piece 2 lies flat, 3 to 6 stand upright and the rest are pawns.
(import-macros {: defmachine} :lemma-machines.macros)
(defmachine klotski
  (const pieces 10)
  (state {:x (array pieces int) :y (array pieces int)})
  (for [i 1 pieces dir 1 4] (input [:slide i :way dir]))
  (init []
    {:x (for [i 1 pieces]
          (if (or (= i 3) (= i 5) (= i 9)) 0 (or (= i 1) (= i 2) (= i 7)) 1 (= i 8) 2 3))
     :y (for [i 1 pieces]
          (if (or (= i 1) (= i 3) (= i 4)) 0 (or (= i 2) (= i 5) (= i 6)) 2 (<= i 8) 3 4))})
  (defn apart [x int y int w int h int u int v int a int b int]
    (or (<= (+ x w) u) (<= (+ u a) x) (<= (+ y h) v) (<= (+ v b) y)))
  ;; The sizes and directions are constants here, so none of them is computed later.
  (for [i 1 pieces dir 1 4]
    (on [:slide i :way dir] true
      (let [w (if (<= i 2) 2 1)
            h (if (or (= i 1) (and (>= i 3) (<= i 6))) 2 1)
            x (+ (at state.x i) (if (= dir 1) -1 (= dir 3) 1 0))
            y (+ (at state.y i) (if (= dir 2) -1 (= dir 4) 1 0))]
        (action [:do-slide i :way dir]
          (and (>= x 0) (<= (+ x w) 4) (>= y 0) (<= (+ y h) 5)
               (for [j 1 pieces :when (not= i j)]
                 (apart x y w h (at state.x j) (at state.y j)
                        (if (<= j 2) 2 1)
                        (if (or (= j 1) (and (>= j 3) (<= j 6))) 2 1))))
          {:x (put state.x i x) :y (put state.y i y)})))))

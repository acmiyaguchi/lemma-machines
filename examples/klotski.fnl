;; Fixed rectangles with one-cell translations. The four vertical dominoes
;; and four pawns are interchangeable in the upstream set-of-sets model.
(local lib (require :examples.lib))
(local M {})
;; x, y, width, height, display label
(local pieces [[1 0 2 2 "K"] [1 2 2 1 "H"]
               [0 0 1 2 "A"] [3 0 1 2 "B"] [0 2 1 2 "C"] [3 2 1 2 "D"]
               [1 3 1 1 "a"] [2 3 1 1 "b"] [0 4 1 1 "c"] [3 4 1 1 "d"]])
(local directions [[:left -1 0] [:up 0 -1] [:right 1 0] [:down 0 1]])

(fn shift [axis i delta]
  (let [v (.. "state." axis i)]
    (case delta 0 v 1 (.. "(+ " v " 1)") _ (.. "(- " v " 1)"))))

(fn M.build [mutant]
  (let [b (lib.machine :klotski)]
    (b.emit "(defn apart [x int y int w int h int u int v int a int b int]
               (or (<= (+ x w) u) (<= (+ u a) x) (<= (+ y h) v) (<= (+ v b) y)))")
    (each [i [x y w h] (ipairs pieces)]
      (b.field (.. "x" i) x 0 (- 4 w))
      (b.field (.. "y" i) y 0 (- 5 h))
      (each [_ [dir dx dy] (ipairs directions)]
        (let [nx (shift "x" i dx)
              ny (shift "y" i dy)
              tests [(.. "(>= " nx " 0)") (.. "(<= " nx " " (- 4 w) ")")
                     (.. "(>= " ny " 0)") (.. "(<= " ny " " (- 5 h) ")")]]
          (each [j [_ _ a b] (ipairs pieces)]
            (when (and (not= i j) (not (and mutant (= i 3) (= j 1))))
              (table.insert tests (string.format "(apart %s %s %d %d state.x%d state.y%d %d %d)"
                                                  nx ny w h j j a b))))
          (b.action (.. "p" i "-" dir) (.. "(and " (table.concat tests " ") ")")
                    (.. ":x" i " " nx " :y" i " " ny)))))
    (b.build)))

(fn key [s]
  (fn pos [i] (+ (. s (.. "x" i)) (* 4 (. s (.. "y" i)))))
  (let [vertical (fcollect [i 3 6] (pos i))
        pawns (fcollect [i 7 10] (pos i))]
    (table.sort vertical)
    (table.sort pawns)
    (.. (string.char (pos 1) (pos 2)) (string.char (table.unpack vertical))
        (string.char (table.unpack pawns)))))

;; Rasterize independently of the rectangle intersection formula.
(fn cells [s]
  (let [grid {}
        shapes []]
    (var valid true)
    (each [i [_ _ w h label] (ipairs pieces)]
      (let [shape []]
        (for [dy 0 (- h 1)]
          (for [dx 0 (- w 1)]
            (let [x (+ dx (. s (.. "x" i)))
                  y (+ dy (. s (.. "y" i)))
                  k (+ 1 x (* y 4))]
              (when (or (not (<= 0 x 3)) (not (<= 0 y 4)) (. grid k))
                (set valid false))
              (tset grid k label)
              (table.insert shape (.. "<<" x "," y ">>")))))
        (table.insert shapes (.. "{" (table.concat shape ",") "}"))))
    (values valid grid (.. "{" (table.concat shapes ",") "}"))))

(fn render [s]
  (let [(ok grid) (cells s)]
    (assert ok)
    (table.concat (fcollect [y 0 4]
                    (table.concat (fcollect [x 1 4] (or (. grid (+ x (* y 4))) "."))))
                  "\n")))

(fn board [s]
  (let [(ok _ literal) (cells s)]
    (assert ok)
    literal))

(fn compare [machine path work]
  (let [samples []
        cases []]
    (each [_ i (ipairs [1 40 80 (- (length path) 1)])]
      (let [s (. path i :state)
            moves []]
        (lib.transitions machine s (fn [t] (table.insert moves (board t))))
        (table.insert samples (board s))
        (table.insert cases (.. "(board = " (board s) " => Actual = {"
                                (table.concat moves ",") "})"))))
    (with-open [f (assert (io.open (.. work "/Moves.tla") :w))]
      (f:write "---- MODULE Moves ----\nEXTENDS SlidingPuzzles\n"
               "Start == board \\in {" (table.concat samples ",") "}\n"
               "Stay == UNCHANGED board\n"
               "Actual == LET holes == Pos \\ UNION board IN UNION {update(e, holes) : e \\in holes}\n"
               "Exact == Klotski = " (. samples 1) " /\\ " (table.concat cases "\n  /\\ ") "\n====\n"))))

(fn M.run []
  (let [machine (M.build false)
        (count hit) (lib.search machine
                      (fn [s]
                        (assert (cells s))
                        (and (= s.x1 1) (= s.y1 3))) key)
        path (lib.replay machine hit)]
    (assert (= 116 hit.depth) "unexpected minimum")
    (assert (= (render (. path 1 :state)) "AKKB\nAKKB\nCHHD\nCabD\nc..d"))
    (each [i node (ipairs path)]
      (when (> i 1)
        (let [before (. path (- i 1) :state)
              delta (accumulate [sum 0 k v (pairs node.state)]
                      (+ sum (math.abs (- v (. before k)))))]
          (assert (= delta 1) "a slide must translate one piece by one cell"))))
    (print count "boards discovered, shortest solution" hit.depth)
    (when (os.getenv :LEMMA_REF_WORK) (compare machine path (os.getenv :LEMMA_REF_WORK)))
    (when (os.getenv :RENDER)
      (each [i node (ipairs path)] (print (.. "\n" (- i 1) "\n" (render node.state))))))
  (let [bad (M.build true)
        (_ hit) (lib.search bad #(not (cells $)) key)]
    (lib.replay bad hit)))

M

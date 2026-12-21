;; Every placement of queens, checked by an independent rule. The declaration
;; is problems/queens.fnl.
(local lib (require :examples.lib))
(local M {})

(fn M.build [n mutant]
  (lib.problem :queens {:state {:row [0 n] :q [0 n]}}
    [["(const n 4)" (.. "(const n " n ")")]
     (when mutant [" (not= taken (- c apart))" ""])]))

(fn board [s n]
  (let [cols []]
    (for [r 1 n]
      (let [c (. s (.. "q" r))]
        (assert (if (<= r s.row) (<= 1 c n) (= c 0)))
        (when (<= r s.row) (table.insert cols c))))
    cols))

(fn legal [cols]
  (let [occupied {}]
    (var ok true)
    (each [r c (ipairs cols)]
      (each [_ line (ipairs [(.. "c" c) (.. "a" (+ r c)) (.. "b" (- r c))])]
        (when (. occupied line) (set ok false))
        (tset occupied line true)))
    ok))

(fn M.run []
  (each [_ n (ipairs [4 8])]
    (let [solutions {}
          states (lib.search (M.build n false)
                   (fn [s]
                     (let [cols (board s n)]
                       (assert (legal cols))
                       (when (= s.row n)
                         (tset solutions (tonumber (table.concat cols)) true))
                       false)))]
      (assert (= states (if (= n 4) 17 2057)))
      (assert (= (lib.size solutions) (if (= n 4) 2 92)))
      (when (= n 4)
        (assert (and (. solutions 2413) (. solutions 3142)))
        (lib.compare :Boards solutions))
      (print n states "prefixes" (lib.size solutions) "solutions")
      (when (os.getenv :RENDER)
        (let [ordered (icollect [solution (pairs solutions)] solution)]
          (table.sort ordered)
          (each [_ solution (ipairs ordered)] (print solution))))))
  (let [bad (M.build 4 true)
        (_ hit) (lib.search bad #(and (= $.row 4) (not (legal (board $ 4)))))]
    (lib.replay bad hit)))

M

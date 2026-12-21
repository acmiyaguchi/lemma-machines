;; Finite Chord field bounds and initial rings, shared by both variants.
(local M {:slots [:head :backup :tail]})

(fn M.ring [b n r initial]
  ;; Initial live peers form an ideal clockwise ring; zero denotes absence.
  (let [size (length initial)]
    (for [i 1 n]
      (let [index (accumulate [idx nil k id (ipairs initial)] (if (= id i) k idx))]
        (fn neighbor [offset]
          (if (and index (or (> size 1) (= offset 1)))
              (. initial (+ 1 (% (+ (- index 1) offset) size))) 0))
        (for [k 1 r] (b.field (.. (. M.slots k) i) (neighbor k) 0 n))
        (b.field (.. :pred i) (neighbor -1) 0 n)))))

(fn M.original-transport [b n]
  (b.field :sender 0 0 n)
  (b.field :target 0 0 n))

(fn M.corrected-transport [b n]
  (for [i 1 n] (b.field (.. :mail i) 0 0 (* n 2))))

M

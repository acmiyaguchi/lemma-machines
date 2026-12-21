;; Independent checks on snapshots only. Walk the first live successor
;; graph, and measure list order by clockwise distance in identifier space.
;; No protocol guards, action names, interpreter or generated invariants.
(local M {})

(fn M.inspect [s n r]
  (let [members []
        lists {}
        best {}
        skipped {}
        ring []
        visited {}]
    (for [i 1 n]
      (when (> (. s (.. :succ i "-1")) 0)
        (table.insert members i)
        (tset lists i [(. s (.. :succ i "-1")) (. s (.. :succ i "-2")) (. s (.. :succ i "-3"))])))
    (var ordered-lists true)
    (each [_ i (ipairs members)]
      (var left i)
      (var distance 0)
      (for [k 1 r]
        (let [right (. lists i k)]
          (when (and (not (. best i)) (. lists right)) (tset best i right))
          (if (= right 0)
              (set ordered-lists false)
              (let [gap (+ 1 (% (- right left 1) n))]
                ;; Enumerate all skipped identifiers, even between backups.
                (for [offset 1 (- gap 1)]
                  (tset skipped (+ 1 (% (+ (- left 1) offset) n)) true))
                (set distance (+ distance gap))))
          (set left right)))
      ;; A complete revolution repeats or passes the owner's identifier.
      (when (>= distance n) (set ordered-lists false)))
    (var connected true)
    (each [_ i (ipairs members)]
      (var cursor (. best i))
      (for [_ 1 (length members) &until (or (not cursor) (= cursor i))]
        (set cursor (. best cursor)))
      (if (not cursor) (set connected false)
          (= cursor i) (table.insert ring i)))
    (var cycles 0)
    (var ordered true)
    (each [k i (ipairs ring)]
      (when (not (. visited i))
        (set cycles (+ cycles 1))
        (var node i)
        (while (not (. visited node))
          (tset visited node true)
          (set node (. best node))))
      ;; Members were visited in ID order. The next one must be the best
      ;; successor, with exactly one wrap back to the first member.
      (when (not= (. best i) (. ring (+ 1 (% k (length ring))))) (set ordered false)))
    (let [principals (icollect [_ i (ipairs members)] (when (not (. skipped i)) i))
          structural (and (= cycles 1) ordered connected)
          invariant (and connected (> (length principals) r))
          ideal (and structural invariant (= (length ring) (length members))
                     (accumulate [ok true k i (ipairs members)]
                       (and ok
                            (= i (. s (.. :pred (. best i))))
                            (accumulate [same true j value (ipairs (. lists i))]
                              (and same (= value
                                           (. members (+ 1 (% (+ (- k 1) j) (length members))))))))))]
      {: members : lists : best : ring : cycles : connected : ordered
       : principals : ordered-lists : structural : invariant : ideal})))

M

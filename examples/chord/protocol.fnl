;; Generate two finite Chord machines from ordinary integer fields and
;; tagged inputs. Each tag selects its peer and, on join, its contact.
;; Zero means no pointer. A nonzero first successor means membership.
(local lib (require :examples.lib))
(local M {})
(local slots [:head :backup :tail])

;; Build expressions in the machine language. A dynamic lookup expands to
;; one pure helper call over the fixed-size vector of peer fields.
(fn form [op ...] (.. "(" op " " (table.concat [...] " ") ")"))
(fn eq [a b] (form "=" a b))
(fn ne [a b] (form :not= a b))
(fn both [...] (form :and ...))
(fn either [...] (form :or ...))
(fn choose [test yes no] (form :if test yes no))
(fn between [a b c] (form :between a b c))
(fn put [key value] (.. " :" key " " value))
(fn field [key i] (.. "state." key i))
(fn every [n predicate]
  (form :and (table.unpack (fcollect [i 1 n] (predicate i)))))

(fn ring [b n r initial]
  ;; Set up an ideal clockwise ring and leave all other IDs unused.
  (let [size (length initial)]
    (for [i 1 n]
      (let [index (accumulate [idx nil k id (ipairs initial)] (if (= id i) k idx))]
        (fn neighbor [offset]
          (if (and index (or (> size 1) (= offset 1)))
              (. initial (+ 1 (% (+ (- index 1) offset) size))) 0))
        (for [k 1 r] (b.field (.. (. slots k) i) (neighbor k) 0 n))
        (b.field (.. :pred i) (neighbor -1) 0 n))))
  (b.emit "(defn between [lo int x int hi int]
             (if (< lo hi) (and (< lo x) (< x hi)) (or (< lo x) (< x hi))))")
  (b.emit "(defn read-peer [id int %s] (if %s 0))"
          (table.concat (fcollect [k 1 n] (.. "v" k " int")) " ")
          (table.concat (fcollect [k 1 n] (.. "(= id " k ") v" k)) " "))
  (fn get [key i]
    (if (= :number (type i)) (field key i)
        (form :read-peer i (table.unpack (fcollect [j 1 n] (field key j))))))
  (fn live [i] (ne (get :head i) 0))
  (fn clear [i]
    (.. (put (.. :pred i) 0)
        (table.concat (fcollect [k 1 r] (put (.. (. slots k) i) 0)))))
  (values get live clear))

;; The original model separates stabilization from delivery of Notified.
;; Bound the transport to one undelivered notification. Joins, failures and
;; local repairs may still interleave with that delivery.
(fn M.original [?singleton]
  (let [n 4
        b (lib.machine :chord-original)
        (get live clear) (ring b n 2 (if ?singleton [1] [1 3]))]
    (b.field :sender 0 0 n)
    (b.field :target 0 0 n)
    (for [i 1 n]
      (let [a (get :head i)
            d (get :backup i)
            p (get :pred i)
            other (get :pred a)
            better (both (live other) (between i other a))
            chosen (choose better other a)
            second (get :head a)
            sender "state.sender"]
        (for [j 1 n]
          (when (not= i j)
            (let [h (get :head j)]
              (b.action (.. "join-" i "-via-" j)
                        (both (eq a 0) (live j) (live h) (between j i h))
                        (put (.. :head i) h)))))
        (b.action (.. "stabilize-" i)
                  (both (live i) (live a) (eq "state.target" 0))
                  (.. (put (.. :head i) chosen) (put :sender i) (put :target chosen)))
        (b.action (.. "notify-" i) (eq "state.target" i)
                  (.. (put (.. :pred i)
                           (choose (both (live i) (either (eq p 0) (between p sender i))) sender p))
                      (put :sender 0) (put :target 0)))
        (b.action (.. "fail-" i)
                  (both (live i) (ne a d)
                        (every n (fn [j]
                                   (let [h (get :head j) k (get :backup j)]
                                     (both (either (ne h i) (live k))
                                           (either (ne k i) (live h)))))))
                  (clear i))
        ;; Omit ineffective Update, Flush and Reconcile events.
        (b.action (.. "update-" i) (both (live i) (eq (get :head a) 0) (ne d 0))
                  (.. (put (.. :head i) d) (put (.. :backup i) 0)))
        (b.action (.. "flush-" i) (both (live i) (ne p 0) (eq (get :head p) 0))
                  (put (.. :pred i) 0))
        (b.action (.. "reconcile-" i)
                  (both (live i) (live a) (ne second d) (either (ne second a) (eq a i)))
                  (put (.. :backup i) second))))
    (b.build)))

;; In the corrected model a peer has one status and one saved ID. Encode
;; idle as zero, Rectifying(sender) as sender, Stabilizing(id) as n + id.
;; A new notification replaces the receiver's old work, as in correctChord.
(fn M.corrected [r]
  (assert (or (= r 2) (= r 3)))
  (let [n (+ r 2)
        b (lib.machine (.. "chord-corrected-" r))
        (get live clear) (ring b n r (if (= r 2) [1 3 4] [1 3 4 5]))]
    (for [i 1 n] (b.field (.. :mail i) 0 0 (* n 2)))
    (b.emit "(defn unskipped [id int owner int a int b int %s]
                (and (not (between owner id a)) (not (between a id b)) %s))"
            (if (= r 3) "c int" "") (if (= r 3) "(not (between b id c))" ""))
    ;; With n=r+2, a permitted failure leaves r+1 peers. Every survivor
    ;; must be a live principal *before* the failure. Also check that each
    ;; survivor retains a live entry, independently of list distinctness.
    (fn can-fail [f]
      (both (live f)
            (every n (fn [i]
                       (when (not= i f)
                         (both (live i)
                               (form :or (table.unpack (fcollect [k 1 r] (ne (field (. slots k) i) f))))
                               (every n (fn [j]
                                          (form :unskipped i j
                                                (table.unpack (fcollect [k 1 r] (field (. slots k) j))))))))))))
    (fn replace-list [i entry]
      (table.concat (fcollect [k 1 r] (put (.. (. slots k) i) (entry k)))))
    (fn receive [i dest own]
      (table.concat (fcollect [j 1 n]
                      (put (.. :mail j) (choose (eq dest j) i (if (= i j) own (get :mail j)))))))
    (for [i 1 n]
      (let [a (get :head i)
            p (get :pred i)
            msg (get :mail i)
            last-id (get (. slots r) i)
            candidate (get :pred a)
            improve (both (live a) (between i candidate a))
            target (choose (live a) a (get :backup i))
            saved (form "-" msg n)]
        (for [j 1 n]
          (when (not= i j)
            (b.action (.. "join-" i "-via-" j)
                      (both (eq a 0) (live j) (between j i (get :head j)))
                      (.. (put (.. :pred i) j)
                          (replace-list i (fn [k] (get (. slots k) j)))))))
        (b.action (.. "fail-" i) (can-fail i) (.. (clear i) (put (.. :mail i) 0)))
        ;; One read of the current head. On timeout drop it, shift and
        ;; pad with the identifier immediately after the previous tail.
        (b.action (.. "stabilize-" i) (both (live i) (eq msg 0))
                  (.. (replace-list i
                        (fn [k]
                          (choose (live a)
                                  (if (= k 1) a (get (. slots (- k 1)) a))
                                  (if (< k r) (get (. slots (+ k 1)) i)
                                      (choose (eq last-id n) 1 (form "+" last-id 1))))))
                      (receive i (choose improve 0 target) (choose improve (form "+" n candidate) 0))))
        ;; Query the closer predecessor separately. It might have failed
        ;; since the first query. Keep the refreshed list in that case.
        (b.action (.. "follow-" i) (both (live i) (form ">" msg n) (between i saved a))
                  (.. (replace-list i
                        (fn [k] (choose (live saved)
                                        (if (= k 1) saved (get (. slots (- k 1)) saved))
                                        (get (. slots k) i))))
                      (receive i (choose (live saved) saved a) 0)))
        (b.action (.. "notify-" i) (both (live i) (form ">" msg 0) (form "<=" msg n))
                  (.. (put (.. :pred i)
                           (choose (either (between p msg i) (eq (get :head p) 0)) msg p))
                      (put (.. :mail i) 0)))))
    (b.build)))

M

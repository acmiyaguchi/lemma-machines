;; Random machines as trees and as source. The random test evaluates the trees,
;; and conformance/surfaces.fnl gives the same sources to the Hy frontend.
(local SIZE 3)
(local COMPARE ["=" :not= :< :<= :> :>=])

;; ----- Generation: trees [op ...], printed as source or evaluated directly.
(fn generator []
  (var fresh 0)
  (var int nil) (var bool nil) (var arr nil) (var queue nil)
  (fn pick [t] (. t (math.random (length t))))
  (fn name [] (set fresh (+ fresh 1)) (.. "v" fresh))
  (fn known [env ...]
    (let [kinds (collect [_ k (ipairs [...])] k true)]
      (icollect [_ v (ipairs env)] (when (. kinds v.kind) v.name))))
  (fn plus [env n kind]
    (let [out (icollect [_ v (ipairs env)] (when (not= v.name n) v))]
      (table.insert out {:name n : kind})
      out))
  (fn local-name [env d body]
    ;; Half the time reuse a visible name, including a loop index.
    (let [kind (pick [:int :bool :arr :queue])
          old (known env :int :index :bool :arr :queue :item)
          n (if (and (< 0 (length old)) (= 1 (math.random 2))) (pick old) (name))
          value ((. {: int : bool : arr : queue} kind) env (- d 1))]
      [:let n value (body (plus env n kind) (- d 1))]))
  (fn range [op env d]
    (let [n (name)]
      [op n (math.random 0 2) (math.random 0 3) (bool (plus env n :index) (- d 1))]))
  (set int (fn [env d]
    (let [names (known env :int :index)
          d1 (- d 1)]
      (if (or (<= d 0) (= 1 (math.random 6)))
          (if (and (< 0 (length (known env :item))) (< (math.random 3) 3))
              [:field (pick (known env :item))]
              (and (< 0 (length names)) (< (math.random 3) 3)) [:var (pick names)]
              (pick [[:lit (math.random -1 4)] [:x] [:in]]))
          (case (math.random 15)
            13 [:length (queue env d1)]
            14 [:get (queue env d1) (int env d1) (int env d1)]
            15 (let [q (queue env d1) n (name)]
                 [:find n q (bool (plus env n :item) d1)])
            1 ["+" (int env d1) (int env d1)]
            2 ["-" (int env d1) (int env d1)]
            3 [:if (bool env d1) (int env d1) (int env d1)]
            4 [:at (arr env d1) (int env d1) (int env d1)]
            5 [:bump (int env d1)]
            6 [:total (arr env d1) (int env d1)]
            7 [:times (math.random -7 9) (int env d1)]
            8 [(pick [:min :max]) (int env d1) (int env d1) (int env d1)]
            9 (let [n (name)] [:count n (bool (plus env n :index) d1)])
            10 (let [r (range :first env d)] (table.insert r (int env d1)) r)
            _ (local-name env d int))))))
  (set bool (fn [env d]
    (let [d1 (- d 1)]
      (if (<= d 0) [(pick COMPARE) (int env 0) (int env 0)]
          (case (math.random 9)
            1 [:and (bool env d1) (bool env d1)]
            2 [:or (bool env d1) (bool env d1)]
            3 [:not (bool env d1)]
            4 (let [r (range :every env d)] (table.insert r (bool env d1)) r)
            5 (let [r (range :some env d)] (table.insert r (bool env d1)) r)
            6 [:same (arr env d1) (arr env d1)]
            7 (local-name env d bool)
            _ [(pick COMPARE) (int env d1) (int env d1)])))))
  (set arr (fn [env d]
    (let [names (known env :arr)
          d1 (- d 1)]
      (if (or (<= d 0) (= 1 (math.random 4)))
          (if (and (< 0 (length names)) (= 1 (math.random 2))) [:var (pick names)] (pick [[:a] [:b]]))
          (case (math.random 4)
            1 (let [n (name)] [:array n (int (plus env n :index) d1)])
            2 (local-name env d arr)
            _ [:put (arr env d1) (int env d1) (int env d1)])))))
  (set queue (fn [env d]
    (let [names (known env :queue)
          d1 (- d 1)]
      (if (or (<= d 0) (= 1 (math.random 4)))
          (if (and (< 0 (length names)) (= 1 (math.random 2))) [:var (pick names)] [:q])
          (case (math.random 5)
            1 (local-name env d queue)
            2 [:if (bool env d1) (queue env d1) (queue env d1)]
            3 [:remove (queue env d1) (int env d1)]
            _ [:push (queue env d1) (int env d1)])))))
  {:q (queue [] 3) :on (bool [] 3) :test (bool [] 2) :x (int [] 3) :a (arr [] 3) :other (int [] 2)
   :send? (bool [] 2) :sent (arr [] 2)
   :each (let [n (name)] [n (bool [{:name n :kind :index}] 2) (int [{:name n :kind :index}] 2)])})

(fn show [e]
  (let [[op a b c d f] e]
    (case op
      :q "state.q" :field (.. a ".k")
      :push (.. "(push " (show a) " {:k " (show b) "})")
      :get (.. "(let [item (at " (show a) " " (show b) " {:k " (show c) "})] item.k)")
      :find (.. "(find [" a " " (show b) "] " (show c) ")")
      :lit (tostring a) :var a :x "state.x" :a "state.a" :in "input.i" :b "input.b"
      :let (.. "(let [" a " " (show b) "] " (show c) ")")
      :every (.. "(and (for [" a " " b " " c "] " (show d) ") " (show f) ")")
      :some (.. "(or (for [" a " " b " " c "] " (show d) ") " (show f) ")")
      :first (.. "(first [" a " " b " " c "] " (show d) " " (show f) ")")
      :count (.. "(count (for [" a " 1 " SIZE "] " (show b) "))")
      :array (.. "(for [" a " 1 " SIZE "] " (show b) ")")
      :times (.. "(* " a " " (show b) ")")
      _ (.. "(" (if (= op :same) "=" op) " "
            (table.concat (icollect [i x (ipairs e)] (when (< 1 i) (show x))) " ") ")"))))

(fn block [g]
  "A checking block from the parts of another machine, over the first one's fields."
  (string.format "
  (checking
    (const extra 2)
    (state {:seen int :log (array size int)}) (init (requires (< extra size)) {:seen 0 :log 0})
    (defn more [q int] (+ (bump q) extra))
    (assume :go %s) (assume :go (< state.seen 9))
    (track :go {:seen (+ state.seen %s) :log %s})
    (input :tick {:i int :b (array size int)})
    (action tick :tick %s {:seen (more state.seen) :log (put state.log 2 %s)})
    (invariant law (<= state.seen (total state.log state.x))))"
    (show g.test) (show g.other) (show g.sent) (show g.send?) (show g.x)))

(fn source [g ?checks]
  (let [[n when? value] g.each]
    (string.format
"(defmachine m (const size 3)
  (state {:x int :a (array size int) :q (queue {:k int})}) (input :go {:i int :b (array size int)})
  (output :sent {:a (array size int) :q (queue {:k int})}) (output :each {:k int :v int})
  (init [] {:x 0 :a 0 :q []})
  (defn bump [q int] (+ q 1))
  (defn total [xs (array size int) q int] (+ (at xs 1) (+ (at xs 2) (+ (at xs 3) q))))
  (on :go %s
    (choose %s
        (action yes {:x %s :a %s :q %s}
          (when %s (emit :sent {:a %s :q state.q}))
          (for [%s 1 size] (when %s (emit :each {:k %s :v %s}))))
      :else (action no {:x %s})))%s)"
      (show g.on) (show g.test) (show g.x) (show g.a) (show g.q) (show g.send?) (show g.sent)
      n (show when?) n (show value) (show g.other)
      (if ?checks (block ?checks) ""))))

{: SIZE : generator : source}

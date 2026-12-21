;; Every form in the language reference appears in some worked example. The list
;; is written by hand, so a new form needs an example or a stated reason.
(local fennel (require :fennel))

(local STATEMENTS [:state :input :output :record :const :init :requires :defn :action :on
                   :choose :let :for :when :emit :invariant])
(local TYPES [:int :bool :str :enum :option :array :queue :set-of])
(local EXPRESSIONS [:and :or :not := :not= :< :<= :> :>= :+ :- :* :min :max :if :default :some?
                    :at :put :count :first :push :remove :length :find :nil])
;; Forms marked by a word or shape inside another form.
(local SHAPES [::else :for-when :for-operand :for-value :for-statement :name-sequence
               :named-array :numbered-array :nested-array :record-in-queue :at-fallback
               :negative-number :string])

(fn files []
  (with-open [p (io.popen "find examples -name '*.fnl' | sort")]
    (icollect [l (p:lines)] l)))

(fn head [x] (and (fennel.list? x) (fennel.sym? (. x 1)) (tostring (. x 1))))

(fn machines [path visit]
  (with-open [f (assert (io.open path))]
    (fn walk [x]
      (if (= :defmachine (head x)) (for [i 3 (length x)] (visit (. x i) :machine))
          (= :table (type x)) (each [_ y (ipairs x)] (walk y))))
    (each [ok x (fennel.parser (f:read :*a) path)] (when ok (walk x)))))

(fn covered [skip]
  (let [seen {}]
    (fn mark [x] (tset seen x true))
    (fn visit [x parent]
      (let [h (head x)]
        (if h
            (do
              (mark h)
              (when (= h :for)
                (mark (case parent
                        (where (or :machine :on :choose :action :when :for)) :for-statement
                        (where (or :and :or)) :for-operand
                        _ :for-value))
                (each [_ w (ipairs (. x 2))] (when (= w :when) (mark :for-when))))
              (when (= h :array)
                (mark (if (= :enum (head (. x 2))) :named-array :numbered-array))
                (when (= :array (head (. x 3))) (mark :nested-array)))
              (when (and (= h :queue) (not (. {:int 1 :str 1 :bool 1} (tostring (. x 2)))))
                (mark :record-in-queue))
              (when (and (= h :at) (. x 4)) (mark :at-fallback))
              (when (and (. {:input 1 :output 1 :action 1 :invariant 1} h) (fennel.sequence? (. x 2)))
                (mark :name-sequence))
              (for [i 2 (length x)] (visit (. x i) h)))
            (fennel.sym? x) (mark (tostring x))
            (= x :else) (mark ::else)
            (= :string (type x)) (when (string.find x " ") (mark :string))
            (= :number (type x)) (when (< x 0) (mark :negative-number))
            (= :table (type x)) (each [_ y (pairs x)] (visit y :table)))))
    (each [_ path (ipairs (files))]
      (when (not (and skip (string.find path skip 1 true))) (machines path visit)))
    seen))

(fn missing [seen]
  (let [out []]
    (each [_ group (ipairs [STATEMENTS TYPES EXPRESSIONS SHAPES])]
      (each [_ name (ipairs group)] (when (not (. seen name)) (table.insert out name))))
    out))

(describe "worked examples"
  (fn []
    (it "use every form of the language"
      (fn [] (assert.are.same [] (missing (covered)))))
    (it "would miss forms without the approval gate"
      (fn [] (assert.is_true (< 0 (length (missing (covered "approval")))))))))

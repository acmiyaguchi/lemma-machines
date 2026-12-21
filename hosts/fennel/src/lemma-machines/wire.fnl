;; Canonical data interchange for trusted elaborator output. Never eval forms.
(local fennel (require :fennel))
(local ir (require :lemma-machines.ir))
(local M {})

;; Percent escapes keep reader-specific string escape rules out of the format.
(fn quote-text [s]
  (fn escape [c]
    (let [b (string.byte c)]
      (if (or (< b 32) (> b 126) (= b 34) (= b 37) (= b 92))
          (string.format "%%%02X" b)
          c)))
  (.. "\"" (s:gsub "." escape) "\""))

(fn encode [x active]
  (case (type x)
    :string (quote-text x)
    :boolean (tostring x)
    :number (do (assert (= :integer (math.type x)) "expected exact integer")
                (tostring x))
    :table
    (let [keys []
          seq? (or (not (next x)) (not= nil (. x 1)))
          parts [(if seq? "(seq" "(record")]]
      (assert (not (. active x)) "cyclic value")
      (tset active x true)
      (each [k (pairs x)]
        (assert (if seq? (= :integer (math.type k)) (= :string (type k)))
                "mixed or unsupported key")
        (table.insert keys k))
      (table.sort keys)
      (each [i k (ipairs keys)]
        (assert (or (not seq?) (= i k)) "sparse sequence")
        (let [v (encode (. x k) active)]
          (table.insert parts (if seq? v (.. "(" (quote-text k) " " v ")")))))
      (tset active x nil)
      (.. (table.concat parts " ") ")"))
    _ (error "unsupported wire value")))

(fn decode [x]
  (if (= :string (type x))
      (pick-values 1 (x:gsub "%%(%x%x)" #(string.char (tonumber $ 16))))
      (or (= :boolean (type x)) (= :integer (math.type x))) x
      (let [_ (assert (fennel.list? x) "expected data form")
            tag (tostring (. x 1))
            out {}]
        (assert (or (= tag :seq) (= tag :record)) "unknown data form")
        (for [i 2 (length x)]
          (let [v (. x i)]
            (if (= tag :seq) (table.insert out (decode v))
                (do
                  (assert (and (fennel.list? v) (= 2 (length v))
                               (= :string (type (. v 1)))) "invalid entry")
                  (tset out (decode (. v 1)) (decode (. v 2)))))))
        out)))

;; Outputs need version 2. Everything else keeps its version 1 bytes, so each
;; document has exactly one valid version.
(fn version [kind data]
  (if (= kind :ir) (if data.outputs 2 1)
      (= :table (type data.events))
      (accumulate [v 1 _ e (ipairs data.events)]
        (if (and (= :table (type e)) e.outputs) 2 v))
      1))

(fn M.write [kind data]
  (assert (or (= kind :ir) (= kind :trace)) "unknown format")
  (ir.assert-printable data)
  (.. "(lemma-" kind " " (version kind data) " " (encode data {}) ")"))

(fn M.read [kind text]
  (let [forms (icollect [_ f (fennel.parser text)] f)
        [form] forms]
    (assert (and (= 1 (length forms)) (fennel.list? form)
                 (= 3 (length form)) (= (.. "lemma-" kind) (tostring (. form 1)))
                 (= :number (type (. form 2)))) "unsupported envelope")
    (assert (or (= 1 (. form 2)) (= 2 (. form 2)))
            (.. "unsupported version " (tostring (. form 2))))
    (let [data (decode (. form 3))]
      (assert (= text (M.write kind data)) "noncanonical encoding")
      data)))

;; An option occupies one explicit slot even when absent in a Lua record.
(fn M.slots [fields record]
  (icollect [_ f (ipairs fields)]
    (let [v (. record f.name)]
      (if (= :option f.type.kind)
          (if (= nil v) [] [v])
          (do (assert (not= nil v) (.. "missing " f.name)) v)))))

;; Outputs keep their order. Each names its kind and fills declared slots.
(fn M.output-slots [m outputs]
  (let [declared (collect [_ o (ipairs m.outputs)] o.kind o.fields)]
    (icollect [_ o (ipairs outputs)]
      {:kind o.type :args (M.slots (assert (. declared o.type) o.type) o)})))

(fn M.unpack-slots [fields xs]
  (assert (= (length fields) (length xs)) "wrong slot count")
  (collect [i f (ipairs fields)]
    f.name (if (= :option f.type.kind) (do
              (assert (and (= :table (type (. xs i))) (<= (length (. xs i)) 1))
                      "invalid option")
              (. xs i 1))
            (. xs i))))

M

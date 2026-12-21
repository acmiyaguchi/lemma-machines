;; Decode the constrained TLC 2.19 text format emitted for Machine.tla.
;; Hex payloads avoid ambiguous quoting and delimiters in state snapshots.
(local M {})

(fn unhex [s]
  (assert (= 0 (% (length s) 2)) "odd hex string")
  (pick-values 1 (s:gsub "%x%x" #(string.char (tonumber $ 16)))))

(fn scalar [v]
  (if (= v "TRUE") true
      (= v "FALSE") false
      (v:match "^%-?%d+$") (tonumber v)
      (unhex (assert (v:match "^\"x(%x*)\"$") (.. "invalid TLC value " v)))))

(fn parse [text]
  "A printed value as nested tables: {:record {...}}, {:tuple [...]} or a scalar."
  (var at 1)
  (fn skip [] (set at (string.find text "%S" at)) (assert at "truncated TLC value"))
  (fn token [s]
    (skip)
    (when (= s (text:sub at (+ at (length s) -1))) (set at (+ at (length s))) true))
  (fn value []
    (if (token "<<")
        (let [out []]
          (while (not (token ">>"))
            (when (< 0 (length out)) (assert (token ",") "expected , in tuple"))
            (table.insert out (value)))
          {:tuple out})
        (token "[")
        (let [out {}]
          (while (not (token "]"))
            (when (next out) (assert (token ",") "expected , in record"))
            (skip)
            (let [name (assert (text:match "^f(%x+)" at) "expected a field")]
              (set at (+ at 1 (length name)))
              (assert (token "|->") "expected |->")
              (tset out (unhex name) (value))))
          {:record out})
        (let [raw (assert (text:match "^[^%s,%]>]+" at) "expected a value")]
          (set at (+ at (length raw)))
          (scalar raw))))
  (value))

(fn plain [x t]
  "x as a machine value. Only a type tells a queue of one from an option."
  (if (not= :table (type x)) x
      x.record (collect [k v (pairs x.record)]
                 (values k (plain v (accumulate [found nil _ f (ipairs (or (?. t :fields) []))]
                                      (if (= f.name k) f.type found)))))
      (= :queue (?. t :kind)) (icollect [_ v (ipairs x.tuple)] (plain v t.of))
      (do (assert (<= (length x.tuple) 1) "unexpected tuple")
          (plain (. x.tuple 1)))))

(fn M.path [text ?fields]
  "The states of a TLC trace. ?fields are the machine's state fields, needed
   to read queues."
  (let [out []
        text (if (text:find "violated by the initial state:" 1 true)
                 (.. "State 1: initial\n" (assert (text:match "initial state:\n(.-)\nFinished")) "\n\n")
                 text)]
    (each [block (text:gmatch "State %d+:[^\n]*\n(.-)\n%s*\n")]
      (let [choice (tonumber (assert (block:match "choice%s*=%s*(%d+)")))
            state (plain (parse (assert (block:match "%f[%w]s%s*=%s*(%[.*)") "missing state"))
                         {:fields (or ?fields [])})]
        (table.insert out {: choice : state})))
    (assert (> (length out) 0) "missing TLC trace")
    out))

M

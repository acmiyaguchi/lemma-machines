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

(fn M.path [text]
  (let [out []
        text (if (text:find "violated by the initial state:" 1 true)
                 (.. "State 1: initial\n" (assert (text:match "initial state:\n(.-)\nFinished")) "\n\n")
                 text)]
    (each [block (text:gmatch "State %d+:[^\n]*\n(.-)\n%s*\n")]
      (let [choice (tonumber (assert (block:match "choice%s*=%s*(%d+)")))
            state {}]
        (each [key raw (block:gmatch "f(%x+)%s*|%->%s*([^,%]]+)")]
          (let [value (raw:gsub "%s+" "")
                name (unhex key)]
            (when (not= value "<<>>")
              (tset state name (scalar (or (value:match "^<<(.-)>>$") value))))))
        (table.insert out {: choice : state})))
    (assert (> (length out) 0) "missing TLC trace")
    out))

M

;; Shared TSV source edits for Quint, TLC and native search.
(local proc (require :verification.lib.proc))
(local M {})

(fn loose-pattern [literal]
  "A Lua pattern matching literal with any run of whitespace where it has
   one, so reformatting the machine source does not break a mutant."
  (let [parts (icollect [word (string.gmatch literal "%S+")]
                (pick-values 1
                             (string.gsub word "[%^%$%(%)%%%.%[%]%*%+%-%?]"
                                          "%%%0")))]
    (table.concat parts "%s+")))

(fn M.replace-once [text from to]
  (let [pattern (loose-pattern from)
        (i j) (string.find text pattern)]
    (when (not i) (error (.. "mutant target not found: " from) 0))
    (when (string.find text pattern (+ j 1))
      (error (.. "mutant target is not unique: " from) 0))
    (.. (string.sub text 1 (- i 1)) to (string.sub text (+ j 1)))))

(fn M.rows [dir]
  (let [rows []]
    (each [line (string.gmatch (or (proc.read (.. dir :/mutants.tsv)) "")
                               "[^\n]+")]
      (when (not (string.match line "^#"))
        (let [[from to expect why] (icollect [c (string.gmatch line "[^\t]+")]
                                     c)]
          (table.insert rows {: from : to : expect : why}))))
    rows))

M

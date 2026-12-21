;; Finite families of ordinary defmachine declarations. Use the compiled step
;; for exhaustive search and replay selected actual paths on both backends.
(local fennel (require :fennel))
(local interp (require :verification.reference.interpreter))
(local runner (require :verification.fixtures.runner))
(local domain (require :verification.domains.domain))
(local mutants (require :verification.lib.mutants))
(local M {})

(fn M.machine [name]
  (let [body []
        fields []
        initial []
        bounds {:state {} :input {}}
        inputs {}]
    (fn emit [fmt ...] (table.insert body (string.format fmt ...)))
    (fn field [k value lo hi]
      (assert (not (. bounds.state k)) k)
      (tset bounds.state k [lo hi])
      (table.insert fields (.. ":" k " int"))
      (table.insert initial (.. ":" k " " value)))
    (fn action [tag guard updates]
      (assert (not (. inputs tag)) tag)
      (tset inputs tag true)
      (emit "(input :%s {})" tag)
      (emit "(action do-%s :%s %s {%s})" tag tag guard updates))
    (fn build []
      (let [text (table.concat ["(import-macros {: defmachine} :lemma-machines.macros)"
                                (.. "(defmachine " name)
                                (.. "(state {" (table.concat fields " ") "})")
                                (.. "(init [] {" (table.concat initial " ") "})")
                                (table.concat body "\n") ")"] "\n")
            filename (.. name ".fnl")
            m (assert (interp.parse text filename))
            d (domain.build m bounds)]
        (when (os.getenv :SHOW_SOURCE) (print text (runner.view bounds)))
        {:src {: text : filename} : m : d :api (fennel.eval text {: filename})}))
    {: emit : field : action : build : bounds}))

;; Read a declaration from problems/, with an optional edit for a planted fault.
(fn M.problem [name bounds ?edits]
  (let [filename (.. "examples/problems/" name ".fnl")
        text (accumulate [text (runner.read-file filename) _ [from to] (ipairs (or ?edits []))]
               (mutants.replace-once text from to))
        m (assert (interp.parse text filename))]
    (when (os.getenv :SHOW_SOURCE) (print text (runner.view bounds)))
    {:src {: text : filename} : m :d (domain.build m bounds) :api (fennel.eval text {: filename})}))

;; Keep construction helpers here and share search and replay with verification.
(local search (require :verification.exploration.search))
(local trace (require :verification.replay.trace))
(each [_ name (ipairs [:key :transitions :search])] (tset M name (. search name)))
(each [_ name (ipairs [:verify-trace :capture :replay])] (tset M name (. trace name)))

(fn M.size [items] (accumulate [n 0 _ (pairs items)] (+ n 1)))

(fn M.compare [name actual]
  (when (os.getenv :LEMMA_REF_WORK)
    (let [expected {}]
      (each [line (io.lines (.. (os.getenv :LEMMA_REF_WORK) "/" name ".data"))]
        (tset expected (assert (tonumber line) line) true))
      (assert (> (M.size expected) 0))
      (assert (not (runner.first-difference name expected actual))
              (.. name " disagrees with TLC"))
      (print (.. name " matched " (M.size expected) " distinct TLC observations")))))

M

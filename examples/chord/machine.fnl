;; Load the two Chord declarations at the sizes the examples explore. Each is an
;; ordinary defmachine module, and an instance edits only its named constant.
(local fennel (require :fennel))
(local domain (require :verification.domains.domain))
(local interp (require :verification.reference.interpreter))
(local mutants (require :verification.lib.mutants))
(local runner (require :verification.fixtures.runner))
(local M {})

(fn load [name default constant bounds]
  (let [filename (.. "examples/chord/" name ".fnl")
        original (runner.read-file filename)
        text (if (= default constant) original
                 (mutants.replace-once original default constant))
        m (assert (interp.parse text filename))]
    (when (os.getenv :SHOW_SOURCE) (print text (runner.view bounds)))
    {:src {: text : filename} : m :d (domain.build m {:state bounds})
     :api (fennel.eval text {: filename})}))

(fn M.original [?singleton]
  (load :original "(const pair true)" (.. "(const pair " (tostring (not ?singleton)) ")")
        {:succ [0 4] :pred [0 4] :sender [0 4] :target [0 4]}))

(fn M.corrected [r]
  (assert (or (= r 2) (= r 3)))
  (let [n (+ r 2)]
    (load :corrected "(const r 3)" (.. "(const r " r ")")
          {:succ [0 n] :pred [0 n] :mail [0 (* 2 n)]})))

M

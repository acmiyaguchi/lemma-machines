;; The steering contract (examples/turn/contract.fnl, #4) over every
;; transition of the bounded turn exploration (examples/turn/space.fnl)
;; on both fixture backends: it has a reachable witness, the original machine
;; satisfies it, the steering mutant that every generated invariant accepts
;; violates it, and each overbroad variant of its precondition has a
;; counterexample in the original. The handwritten steering fixtures stay an
;; independent check in verification/machines/fixtures.fnl.
(local fennel (require :fennel))
(set fennel.path (.. fennel.path ";./?.fnl"))
(local runner (require :verification.fixtures.runner))
(local space (require :examples.turn.space))
(local contract (require :examples.turn.contract))

(local TURN :examples/turn/machine.fnl)
(local MUTANTS :examples/turn/mutants.tsv)
(local LIMITS [1 2 3 7])
(local CHOICES [:nil :none :auto :required])
(local BACKENDS [:compiled :interpreter])

(fn observe [backend ?read]
  (contract.observe (. runner.backends backend)
                    {:text ((or ?read runner.read-file) TURN) :filename TURN}
                    (space.initials LIMITS CHOICES) (space.inputs)
                    ;; The original never leaves these bounds; a mutant that
                    ;; drives the budget negative would otherwise not stop.
                    (fn [s] (>= s.remaining 0))))

(fn mutant-rows []
  (let [out []]
    (each [line (string.gmatch (runner.read-file MUTANTS) "[^\n]+")]
      (when (not (string.match line "^#"))
        (let [[from to expect why] (icollect [c (string.gmatch line "[^\t]+")]
                                     c)]
          (table.insert out {: from : to : expect : why}))))
    out))

(fn loose-pattern [literal]
  ;; As verification/machines/check.fnl applies mutants: any whitespace run in the
  ;; row matches any whitespace run in the source.
  (table.concat (icollect [word (string.gmatch literal "%S+")]
                  (pick-values 1 (string.gsub word "[%^%$%(%)%%%.%[%]%*%+%-%?]"
                                              "%%%0")))
                "%s+"))

(fn mutant-read [row]
  (fn [path]
    (let [text (runner.read-file path)
          pattern (loose-pattern row.from)
          (i j) (string.find text pattern)]
      (if (not= path TURN) text
          (do
            (assert i (.. "mutant target not found: " row.from))
            (assert (not (string.find text pattern (+ j 1)))
                    (.. "mutant target is not unique: " row.from))
            (.. (string.sub text 1 (- i 1)) row.to (string.sub text (+ j 1))))))))

(fn show [v] (.. (runner.view v.pre) " " (runner.view v.input) " -> "
                 (runner.view v.post) ": " v.why))

(describe "steering contract"
          (fn []
            (each [_ backend (ipairs BACKENDS)]
              (it (.. "has a reachable witness and holds on the original ["
                      backend "]")
                  (fn []
                    (let [r (contract.check (observe backend))]
                      (assert.is_true (< 0 r.applicable))
                      ;; A witness starts with a refusal, so the reset is
                      ;; observable: tools disabled, a refused call, a
                      ;; continued request, then a steered reply.
                      (assert.is_true (< 0 (length r.witnesses)))
                      (assert.is_true (accumulate [any false _ w (ipairs r.witnesses)]
                                        (or any
                                            (and (= w.input.stop :stop)
                                                 (not w.input.calls?)
                                                 (= w.pre.refusals 1)
                                                 (= w.post.refusals 0)))))
                      (assert.same [] (icollect [_ v (ipairs r.violations)]
                                        (show v))))))
              (it (.. "rejects the steering mutant [" backend "]")
                  (fn []
                    (let [row (runner.mutant-row MUTANTS :survives)
                          r (contract.check (observe backend (mutant-read row)))]
                      (assert.is_true (< 0 (length r.violations)))
                      (each [_ v (ipairs r.violations)]
                        (assert.is_true (< 0 v.pre.refusals))
                        (assert.equal (.. "post.refusals = " v.pre.refusals
                                          ", expected 0")
                                      v.why))))))
            (it "is narrow: it ignores the mutants the generated invariants catch"
                (fn []
                  ;; Evidence that the contract restates one rule, not the
                  ;; machine: every other mutant leaves steered polls intact.
                  (var narrow 0)
                  (each [_ row (ipairs (mutant-rows))]
                    (when (or (= row.expect :deterministic)
                              (string.find row.expect "^inv_"))
                      (set narrow (+ narrow 1))
                      (let [r (contract.check (observe :compiled
                                                       (mutant-read row)))]
                        (assert.same [] (icollect [_ v (ipairs r.violations)]
                                          (.. row.why ": " (show v)))))))
                  (assert.equal 5 narrow)))
            (it "has a counterexample to each overbroad precondition"
                (fn []
                  (let [ts (observe :compiled)]
                    (fn refuted [rule pred]
                      (let [r (contract.check ts rule)]
                        (accumulate [any false _ v (ipairs r.violations)]
                          (or any (pred v)))))

                    ;; A newly refused tool call: steered, but it counts itself.
                    (assert.is_true (refuted :any-steered-reply
                                             (fn [v]
                                               (and v.input.calls?
                                                    (= v.post.phase :refuse)
                                                    (= v.post.refusals 1)))))
                    ;; A length stop with calls dispatches all the same.
                    (assert.is_true (refuted :stop-not-tool-use
                                             (fn [v]
                                               (and (= v.input.stop :length)
                                                    v.input.calls?
                                                    (not= v.post.phase :poll)))))
                    ;; An error fails the turn and keeps the refusal.
                    (assert.is_true (refuted :steered-including-errors
                                             (fn [v]
                                               (and (= v.post.phase :failed)
                                                    (= v.post.refusals 1)))))
                    ;; Unsteered polls keep earlier refusals.
                    (assert.is_true (refuted :unsteered-too
                                             (fn [v]
                                               (and (not v.input.steered?)
                                                    (= v.post.phase :poll)
                                                    (= v.post.refusals 1)))))
                    ;; Outside a request a reply has no transition.
                    (assert.is_true (refuted :any-phase
                                             (fn [v] (= nil v.post)))))))))

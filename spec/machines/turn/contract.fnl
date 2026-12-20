;; An independent transition contract for the steering rule of the turn
;; policy (#4), stated over observed pre-state, input and post-state values.
;; It never reads the machine source, the IR, action names or the generated
;; model: it judges whatever a backend reports, so a source defect that both
;; backends and every generated invariant accept can still violate it.
;; See docs/steering-contract.md for the statement and its limits.
;;
;; Steered polling reply. If
;;   pre.phase = request, input is a reply, input.steered? is true,
;;   input.stop is not error, and the reply dispatches no tools
;;   (no calls, or the provider aborted and its calls are discarded),
;; then the reply is accepted and
;;   post.phase     = poll
;;   post.remaining = pre.remaining - 1
;;   post.refusals  = 0
;;   post.disabled?, post.error and post.cap? equal their pre values.
;;
;; M.rules also holds deliberately overbroad variants of the precondition;
;; each must be refuted by the original machine (contract_test.fnl).

(local M {})

(fn dispatches? [input]
  "The reply hands tool calls to the host: it carries calls and was not
   aborted. A length stop with calls still dispatches."
  (and input.calls? (not= input.stop :aborted)))

(fn reply? [input] (= input.type :reply))

(fn M.steered-poll? [pre input]
  "The precondition of the contract."
  (and (= pre.phase :request) (reply? input) input.steered?
       (not= input.stop :error) (not (dispatches? input))))

(fn M.conclusion [pre post]
  "Violated clauses of the conclusion for an accepted transition, as a list
   of strings (empty when it holds). `post` nil means the input was rejected."
  (if (= nil post)
      ["the reply was rejected"]
      (let [out []]
        (fn want [field expected]
          (when (not= (. post field) expected)
            (table.insert out
                          (string.format "post.%s = %s, expected %s" field
                                         (tostring (. post field))
                                         (tostring expected)))))

        (want :phase :poll)
        (want :remaining (- pre.remaining 1))
        (want :refusals 0)
        (want :disabled? pre.disabled?)
        (want :error pre.error)
        (want :cap? pre.cap?)
        out)))

;; Precondition variants. :steered-poll is the contract; the others each drop
;; or weaken one conjunct and must have a counterexample in the original.
(set M.rules
     {:steered-poll M.steered-poll?
      ;; Drops "dispatches no tools": a steered refused tool call counts
      ;; itself, so it leaves one refusal, and a dispatching reply never polls.
      :any-steered-reply (fn [pre input]
                           (and (= pre.phase :request) (reply? input)
                                input.steered? (not= input.stop :error)))
      ;; Tests dispatch by the stop reason instead of the content: a length
      ;; stop with calls still dispatches.
      :stop-not-tool-use (fn [pre input]
                           (and (= pre.phase :request) (reply? input)
                                input.steered? (not= input.stop :error)
                                (not= input.stop :tool-use)))
      ;; Drops "not an error": an error reply fails the turn and keeps the
      ;; refusal count.
      :steered-including-errors (fn [pre input]
                                  (and (= pre.phase :request) (reply? input)
                                       input.steered?
                                       (not (dispatches? input))))
      ;; Drops "steered": an unsteered poll keeps earlier refusals.
      :unsteered-too (fn [pre input]
                       (and (= pre.phase :request) (reply? input)
                            (not= input.stop :error) (not (dispatches? input))))
      ;; Drops "phase is request": outside a request a reply is rejected.
      :any-phase (fn [pre input]
                   (and (reply? input) input.steered? (not= input.stop :error)
                        (not (dispatches? input))))})

(fn M.check [transitions ?rule]
  "Judge observed transitions ({: pre : input : post}, post nil when
   rejected) against the conclusion under precondition `?rule` (a name in
   M.rules, default :steered-poll). Returns {: applicable : witnesses
   : violations}: transitions meeting the precondition, those of them that
   start with at least one refusal (so the reset is observable), and
   {: pre : input : post : why} for each failure."
  (let [pre? (assert (. M.rules (or ?rule :steered-poll))
                     (.. "unknown rule " (tostring ?rule)))
        out {:applicable 0 :witnesses [] :violations []}]
    (each [_ t (ipairs transitions)]
      (when (pre? t.pre t.input)
        (set out.applicable (+ out.applicable 1))
        (when (< 0 t.pre.refusals) (table.insert out.witnesses t))
        (let [why (M.conclusion t.pre t.post)]
          (when (< 0 (length why))
            (table.insert out.violations
                          {:pre t.pre
                           :input t.input
                           :post t.post
                           :why (table.concat why "; ")})))))
    out))

;; ----- Observation ------------------------------------------------------------

(fn copy [x]
  (if (= :table (type x))
      (collect [k v (pairs x)] k (copy v))
      x))

(fn key [x]
  (let [parts (icollect [k v (pairs x)] (.. (tostring k) "=" (tostring v)))]
    (table.sort parts)
    (table.concat parts ",")))

(fn M.observe [backend src initials inputs ?explore?]
  "Every transition a fixture backend (spec/machines/fixtures/runner.fnl)
   reports while exploring `src` breadth-first from each argument tuple in
   `initials`, offering every input in `inputs` in every reachable state.
   A successor for which `?explore?` returns false is recorded but not
   explored further, which keeps a mutant with an unbounded counter finite.
   Returns a list of {: pre : input : post}, post nil when rejected."
  (let [p (backend.prepare src)
        h (assert p.machine (or p.diagnostic "no machine"))
        queue []
        seen {}
        out []]
    (fn enqueue [s]
      (when (not (. seen (key s)))
        (tset seen (key s) true)
        (table.insert queue s)))

    (each [_ args (ipairs initials)]
      (let [r (backend.initial h args)]
        (when r.state (enqueue r.state))))
    (each [_ s (ipairs queue)]
      (each [_ input (ipairs inputs)]
        (let [r (backend.transition h (copy s) (copy input))]
          (table.insert out {:pre s : input :post r.successor})
          (when (and r.successor (or (= nil ?explore?) (?explore? r.successor)))
            (enqueue r.successor)))))
    out))

M

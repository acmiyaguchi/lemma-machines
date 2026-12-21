;; The approval laws in every reachable state of a small domain, planted faults
;; and an independent account of which calls may run.
(local fennel (require :fennel))
(local domain (require :verification.domains.domain))
(local explorer (require :verification.exploration.explorer))
(local interp (require :verification.reference.interpreter))
(local mutants (require :verification.lib.mutants))
(local runner (require :verification.fixtures.runner))
(local DIR "examples/approval/")
(local TEXT (runner.read-file (.. DIR "policy.fnl")))

(fn search [text]
  (let [m (assert (interp.parse text "policy.fnl"))]
    (explorer.search m (domain.build m (fennel.dofile (.. DIR "domain.fnl"))))))

;; Drives a policy with fixed pseudo-random inputs. The host remembers, without
;; looking at the state, which calls it was told to ask about and which tools a
;; person allowed. Returns the first thing it should not have been told.
(fn violation [text]
  (let [api (fennel.eval text {:filename "policy.fnl"})
        allowed {:read true}
        asked {}
        tools [:read :shell :write]
        choices [:once :always :deny]]
    (var (s seed next bad) (values (api.initial) 7 1 nil))
    (fn roll [n]
      (set seed (% (+ (* seed 1103515245) 12345) 2147483648))
      (+ 1 (% (// seed 65536) n)))
    (for [_ 1 3000 &until bad]
      (let [input (case (roll 4)
                    1 {:type :elapsed :ticks (- (roll 3) 1)}
                    2 {:type :answer :id (math.max 1 (- next (roll 6))) :choice (. choices (roll 3))}
                    _ {:type :request :tool (. tools (roll 3))})]
        (when (< 0 (length (api.enabled s input)))
          (let [(post outputs) (api.step s input)
                before (. asked input.id)]
            (when (= input.type :request)
              (when (not= 1 (length outputs)) (set bad :unanswered-request))
              (set next (+ next 1)))
            (each [_ o (ipairs outputs)]
              (if (= o.type :ask) (tset asked o.call-id o.call-tool)
                  (= o.type :run)
                  (if (= input.type :request)
                      (when (not (. allowed o.call-tool)) (set bad :ran-without-permission))
                      (do
                        (when (or (= input.choice :deny) (not= before o.call-tool))
                          (set bad :ran-without-answer))
                        (when (= input.choice :always) (tset allowed o.call-tool true))
                        (tset asked o.call-id nil)))
                  (= o.reason :denied) (tset asked o.id nil)))
            (when (and before (= input.type :answer) (. asked input.id))
              (set bad :answer-lost))
            (set s post)))))
    bad))

(describe "approval gate"
  (fn []
    (it "keeps its laws wherever a run stays in the domain or leaves it"
      (fn []
        (let [r (search TEXT)]
          (assert.is_true r.complete? r.name)
          (assert.are.equal 126 r.states)
          (assert.is_true (< 0 r.outside)))))
    (it "breaks a law under each planted fault"
      (fn []
        (each [_ [from to law] (ipairs
            [["(min burst (+ state.credit (* 2 input.ticks)))" "(+ state.credit (* 2 input.ticks))" :credit-in-range]
             ["(> state.credit 0)" "(>= state.credit 0)" :credit-in-range]
             ["(action hold {: next :waiting" "(action hold {:waiting" :ids-are-new]
             ["(put state.allowed call.tool" "(put state.allowed :read" :reading-stays-allowed]
             ["(push state.waiting call)" "(push (push state.waiting call) call)" :ids-wait-once]])]
          (assert.are.equal law (. (search (mutants.replace-once TEXT from to)) :name) from))))
    (it "runs only what is allowed or was approved"
      (fn [] (assert.is_nil (violation TEXT))))
    (it "tells the host's account apart from each fault the laws miss"
      (fn []
        (each [_ [from to found] (ipairs
            [["(not (at state.allowed input.tool))" "(= input.tool :write)" :ran-without-permission]
             ["(= input.choice :deny)" "(= input.choice :once)" :ran-without-answer]
             ["(emit :ask {: call})" "" :unanswered-request]
             ["(emit :run {: call})))))" ")))))" :answer-lost]])]
          (let [text (mutants.replace-once TEXT from (if (= found :answer-lost) "))))" to))]
            (assert.is_true (. (search text) :complete?) from)
            (assert.are.equal found (violation text) from)))))))

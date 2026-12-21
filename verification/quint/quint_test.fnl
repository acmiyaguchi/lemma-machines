;; The Quint adapter emits only shapes Quint parses (issue #1). A machine with
;; a zero-parameter init or helper gets vals named without parens, and a
;; single state field maps its value set without a one-element tuple pattern.
;; Expected lines are written by hand from the Quint grammar; make models
;; typechecks and simulates the full models of verification/fixtures/{shape-control,
;; nullary-init,single-field,nullary-single}.
(local fennel (require :fennel))
(local ir (require :lemma-machines.ir))
(local quint (require :verification.quint.quint))

(local checker (ir.new {:sym? fennel.sym?
                        :list? fennel.list?
                        :sequence? fennel.sequence?}))

(fn elaborate [path]
  (let [text (with-open [f (assert (io.open path))] (f:read :a))]
    (var form nil)
    (each [_ f (fennel.parser text path)]
      (when (and (fennel.list? f) (= :defmachine (tostring (. f 1))))
        (set form f)))
    (checker.elaborate-form form)))

(fn model [name]
  (let [dir (.. "verification/fixtures/" name)
        m (elaborate (.. dir :/machine.fnl))]
    (values (quint.model m (fennel.dofile (.. dir :/domain.fnl))) m)))

(fn has [text line]
  (assert.truthy (string.find text line 1 true)
                 (.. "missing: " line "\n" text)))

(fn nullary-calls [text]
  "Zero-argument definitions or calls Quint rejects (QNT000); the
   method call oneOf() is legal."
  (let [stripped (string.gsub text "%.oneOf%(%)" "")]
    (assert.falsy (string.find stripped "[%w_]%(%)")
                  (.. "empty parameter list:\n" text))))

(fn lacks [text needle]
  (assert.falsy (string.find text needle 1 true)
                (.. "unexpected: " needle "\n" text)))

(describe "Quint model shapes"
          (fn []
            (it "keeps parameterized definitions for the multi-field control"
                (fn []
                  (let [text (model :shape-control)]
                    (has text "  pure def initOk(start: int): bool = and { (start >= 0) }")
                    (has text "  pure def initial(start: int): State = { n: start, on: true }")
                    (has text "  pure val S_n: Set[int] = Set(0, 1, 2, 3)")
                    (has text "  pure val S_on: Set[bool] = Set(false, true)")
                    (has text "s.n.in(S_n), s.on.in(S_on), last.in(LAST), allInvariants")
                    (has text "  action initWith(start: int): bool = all { initOk(start), s' = initial(start), last' = \"init\" }")
                    (has text "    nondet start = P_start.oneOf()\n    initWith(start)\n"))))
            (it "emits a zero-parameter init and helper as vals"
                (fn []
                  (let [text (model :nullary-init)]
                    (has text "  pure val h_cap: int = 3")
                    (has text "  pure val initOk: bool = and { (0 < h_cap) }")
                    (has text "  pure val initial: State = { n: 0, on: true }")
                    (has text "(s.n < h_cap)")
                    (has text "  action initWith: bool = all { initOk, s' = initial, last' = \"init\" }")
                    (has text "  action init = {\n    initWith\n  }")
                    (nullary-calls text))))
            (it "maps a single field's values without a tuple pattern"
                (fn []
                  (let [text (model :single-field)]
                    (has text "  type State = { level: int }")
                    (has text "  pure val S_level: Set[int] = Set(0, 1, 2, 3)")
                    (lacks text "tuples(")
                    (has text "  pure def initial(start: int): State = { level: start }"))))
            (it "handles both shapes together"
                (fn []
                  (let [text (model :nullary-single)]
                    (has text "  pure val initOk: bool = true")
                    (has text "  pure val initial: State = { n: 0 }")
                    (has text "  pure val S_n: Set[int] = Set(0, 1, 2)")
                    (has text "  action initWith: bool = all { initOk, s' = initial, last' = \"init\" }")
                    (nullary-calls text)
                    (lacks text "tuples("))))
            (it "writes single-field literals and fixture claims"
                (fn []
                  (let [(_ m) (model :single-field)]
                    (assert.are.equal "{ level: 2 }"
                                      (quint.state-literal m {:level 2}))
                    (assert.are.equal "{ tag: \"raise\", by: 2 }"
                                      (quint.input-literal m
                                                           {:type :raise :by 2}))
                    (assert.are.equal "and { initOk(1), initial(1) == { level: 1 } }"
                                      (quint.expectation m
                                                         {:init [1]
                                                          :post {:level 1}}))
                    (assert.are.equal (.. "and { enabledCount({ level: 2 }, { tag: \"raise\", by: 2 }) == 0, "
                                          "actionOf({ level: 2 }, { tag: \"raise\", by: 2 }) == \"none\" }")
                                      (quint.expectation m
                                                         {:pre {:level 2}
                                                          :input {:type :raise
                                                                  :by 2}
                                                          :enabled []
                                                          :raises "x"})))))
            (it "claims a zero-parameter initialization without parens"
                (fn []
                  (let [(_ m) (model :nullary-single)]
                    (assert.are.equal "and { initOk, initial == { n: 0 } }"
                                      (quint.expectation m
                                                         {:init [] :post {:n 0}}))
                    (assert.are.equal (.. "and { g_tick({ n: 1 }, { tag: \"tick\" }), "
                                          "enabledCount({ n: 1 }, { tag: \"tick\" }) == 1, "
                                          "actionOf({ n: 1 }, { tag: \"tick\" }) == \"tick\", "
                                          "successor({ n: 1 }, { tag: \"tick\" }) == { n: 2 } }")
                                      (quint.expectation m
                                                         {:pre {:n 1}
                                                          :input {:type :tick}
                                                          :enabled [:tick]
                                                          :post {:n 2}})))))))

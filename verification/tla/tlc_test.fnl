;; Pin choice decoding independently of Java and the generated operator names.
(local tlc (require :verification.tla.tlc))
(local tla (require :verification.tla.tla))
(local interp (require :verification.reference.interpreter))

(describe "TLC evidence"
  (fn []
    (it "distinguishes absent from false in the initial-state error format"
      (fn []
        (assert.are.same [{:choice 2 :state {:n -1 :b false :s "a\"b"}}]
          (tlc.path "Error: Invariant Inv1 is violated by the initial state:
 /\\ choice = 2
 /\\ s = [f6E |-> -1, f61 |-> <<>>, f62 |-> <<FALSE>>, f73 |-> \"x612262\"]
Finished in 01s at test"))))
    (it "rejects missing traces and invalid scalar payloads"
      (fn []
        (assert.has_error #(tlc.path "Error: no trace"))
        (assert.has_error #(tlc.path "State 1: test\nchoice = 1\ns = [f61 |-> ???]\n\n"))))
    (it "keeps names distinct and escapes strings even in nullary models"
      (fn []
        (let [m (assert (interp.parse "(defmachine tiny
                    (state {:x-y int :x_y str})
                    (input :next {})
                    (init [] {:x-y 0 :x_y \"a\\\"b\"})
                    (action go :next true {:x-y 1}))" "tiny.fnl"))
              (model cfg) (tla.model m {:state {:x-y [0 1]}})]
          (each [_ part (ipairs ["f782D79" "f785F79" "\"x612262\"" "Params == <<<<>>>>"])]
            (assert.truthy (model:find part 1 true)))
          (assert.truthy (cfg:find "INVARIANT Deterministic InDomain" 1 true)))))))

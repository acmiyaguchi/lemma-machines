;; Distinguish native Lua wraparound from checked portable execution on
;; identical declarations, including an overflow hidden by the final value.
(local fennel (require :fennel))
(local interp (require :spec.machines.interpreter))
(local runner (require :spec.machines.fixtures.runner))
(local portable (require :portable.lua))

(fn checked [path]
  (portable.compile (assert (interp.parse (runner.read-file path) path))))

(describe "integer execution profiles"
  (fn []
    (it "checks intermediates even when the mathematical result fits"
        (fn []
          (let [path "portable/machines/probe.fnl"
                native (fennel.eval (.. "(import-macros {: defmachine} :lemma-machines.macros) "
                                     (runner.read-file path)))
                strict (checked path)]
            (each [_ [n tag] (ipairs [[math.maxinteger :up] [math.mininteger :down]])]
              (let [s {:a n :b 1 :ready true :text ""}
                    i {:type tag}]
                (assert.same s (native.step s i))
                (assert.same [tag] (strict.enabled s i))
                (assert.has_error #(strict.step s i) "integer overflow")))
            (let [s {:a math.maxinteger :b 1 :ready true :text ""}]
              (assert.same 0 (. (strict.step s {:type :lazy}) :a))
              (assert.same 0 (. (native.step s {:type :fallback :v 0}) :a))
              (assert.has_error #(strict.step s {:type :fallback :v 0}) "integer overflow")))))
    (it "can change guard selection or reject the caller before dispatch"
        (fn []
          (let [native (require :spec.machines.tutorial.machine)
                strict (checked "spec/machines/tutorial/machine.fnl")
                s {:count math.mininteger :limit 1 :mode :counting}
                i {:type :add :by 1}
                extra {:type :add :by 1 :other true}]
            (assert.same [:add-to-limit] (native.enabled s i))
            (assert.has_error #(strict.enabled s i) "integer overflow")
            (assert.has_error #(strict.step s i) "integer overflow")
            (assert.same [:add-below] (native.enabled (native.initial 3) extra))
            (assert.has_error #(strict.enabled (strict.initial 3) extra) "malformed"))))))

;; Check identity at the API boundary and hide a two-stage update behind one step.
(local f (require :fennel))
(local runner (require :verification.fixtures.runner))
(local refinement (require :verification.correspondence.refinement))
(local companion (require :verification.spec.check))
(local wire (require :lemma-machines.wire))

(fn source [text]
  {:filename "projection.fnl"
   :text (.. "(import-macros {: defmachine} :lemma-machines.macros)" text)})

(describe "direct refinement of finite decisions"
  (fn []
    (each [_ [name queries] (ipairs [[:counter 168] [:turn 2279]])]
      (it (.. "checks all accepted and disabled calls for " name)
        (fn []
          (let [dir (.. "examples/" name "/")
                filename (.. dir "machine.fnl")
                result (refinement.direct {: filename :text (runner.read-file filename)}
                                          (f.dofile (.. dir "domain.fnl")))]
            (assert.is_true result.complete?)
            (assert.are.equal queries result.queries)
            (assert.are.equal queries (+ result.edges result.disabled))))))))

(describe "projected safety refinement"
  (fn []
    (local concrete
      (refinement.relation
        (source "(defmachine concrete
                  (state {:done bool :busy bool}) (init [] {:done false :busy false})
                  (input :begin) (input :commit) (input :spin)
                  (action prepare :begin (not (or state.done state.busy)) {:busy true})
                  (action wait :spin state.busy {})
                  (action publish :commit state.busy {:done true :busy false}))") {}))
    (local abstract
      (refinement.relation
        (source "(defmachine abstract
                  (state {:ready bool}) (init [] {:ready false})
                  (input :finish) (action complete :finish (not state.ready) {:ready true}))") {}))
    (fn state [s] {:ready s.done})
    (fn label [input _action]
      (if (= input.type :commit) (values {:type :finish} :complete) :internal))
    (it "accepts invisible preparation and indefinite internal spinning"
      (fn []
        (assert.same {:roots 1 :visible 1 :hidden 2}
                     (refinement.project concrete abstract state label))))
    (it "needs a separate progress assumption to rule out infinite spinning"
      (fn []
        (let [[unfair fair] (companion.run concrete.src
              {:filename "progress.fnl"
               :text "(defenvironment any)
                      (defenvironment fair (weak-fair :commit))
                      (defproperty finishes (eventually state.done))
                      (verify concrete (under any) (check finishes))
                      (verify concrete (under fair) (check finishes))"})]
          (assert.is_false unfair.hit.terminal)
          (assert.is_nil fair.hit)
          (assert.same [] fair.missing))))
    (it "replays bad roots, visible changes during hidden work and wrong labels"
      (fn []
        (each [_ [kind project rename] (ipairs
            [[:root (fn [_] {:ready true}) label]
             [:stutter (fn [s] {:ready s.busy}) label]
             [:label state (fn [i] (if (= i.type :commit) (values {:type :finish} :wrong) :internal))]
             [:successor (fn [_] {:ready false}) label]])]
          (let [result (refinement.project concrete abstract project rename)]
            (assert.are.equal kind result.failure)
            (assert.is_true (> (length (. (wire.read :trace result.trace) :events)) 0))))))))

(describe "projected outputs"
  (fn []
    (fn machine [name body] (refinement.relation (source (.. "(defmachine " name " " body ")")) {}))
    (local abstract
      (machine :abstract "(state {:ready bool}) (init [] {:ready false}) (input :finish)
        (output :done {}) (action complete :finish (not state.ready) {:ready true} (emit :done))"))
    (fn concrete [prepare publish]
      (machine :concrete (.. "(state {:done bool :busy bool}) (init [] {:done false :busy false})
        (input :begin) (input :commit) (output :done {}) (output :log {})
        (action prepare :begin (not (or state.done state.busy)) {:busy true} " prepare ")
        (action publish :commit state.busy {:done true :busy false} " publish ")")))
    (fn check [c ?outputs]
      (refinement.project c abstract (fn [s] {:ready s.done})
        (fn [i] (if (= i.type :commit) (values {:type :finish} :complete) :internal)) ?outputs))
    (fn without-logs [outputs] (icollect [_ o (ipairs outputs)] (when (not= o.type :log) o)))
    (it "requires equal visible outputs and silent hidden steps"
      (fn []
        (assert.same {:roots 1 :visible 1 :hidden 1} (check (concrete "" "(emit :done)")))
        ;; The states agree in every case below.
        (assert.are.equal :outputs (. (check (concrete "" "")) :failure))
        (assert.are.equal :outputs (. (check (concrete "" "(emit :done) (emit :done)")) :failure))
        (assert.are.equal :hidden-output (. (check (concrete "(emit :log)" "(emit :done)")) :failure))))
    (it "applies an explicit output mapping and replays outputs"
      (fn []
        (let [c (concrete "(emit :log)" "(emit :log) (emit :done)")]
          (assert.is_nil (. (check c without-logs) :failure))
          (let [trace (wire.read :trace (. (check c) :trace))]
            (assert.same [{:kind :log :args []}] (. trace.events 2 :outputs))))))))

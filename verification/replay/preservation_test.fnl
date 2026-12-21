;; Check the entire reachable relation and corrupt only emitted AST nodes.
(local fennel (require :fennel))
(local diff (require :verification.replay.differential))
(local explorer (require :verification.exploration.explorer))
(local runner (require :verification.fixtures.runner))
(local interp (require :verification.reference.interpreter))
(local domain (require :verification.domains.domain))

(fn validate [name]
  (let [dir (.. (if (= name :tutorial) "examples/counter" (= name :turn) "examples/turn" (.. "verification/fixtures/" name)) "/")
        filename (.. dir "machine.fnl")
        text (runner.read-file filename)
        m (assert (interp.parse text filename))
        d (domain.build m (fennel.dofile (.. dir "domain.fnl")))
        result (explorer.validate {: filename : text} m d)]
    (assert result.complete? (runner.view result))
    [result.tuples result.initials result.states result.queries result.disabled result.edges]))

(local source
  {:filename "priority.fnl"
   :text "(defmachine priority
            (state {:x int :y int})
            (input :go {})
            (init [] {:x 1 :y 2})
            (action first :go true {:x state.y :y state.x})
            (action second :go true {:x state.y :y state.x}))"})

(fn probe [?edit]
  (let [backend (diff.emitted-backend :test nil ?edit)
        machine (assert (. (backend.prepare source) :machine))
        h (interp.load (assert (interp.parse source.text source.filename)))]
    (diff.transition backend h machine {:x 1 :y 2} {:type :go})))

(fn dispatch [form]
  (let [bindings (. form 2)
        step (. form 3 :step-with-action)]
    (accumulate [found nil i v (ipairs bindings) &until found]
      (when (= v step) (. bindings (+ i 1) 3)))))

(describe "translation validation"
  (fn []
    (it "checks every tuple and reachable input"
        (fn []
          (assert.same [3 3 21 168 117 51] (validate :tutorial))
          (assert.same [9 6 53 2279 1935 344] (validate :turn))))
    (it "observes priority even with identical successors"
        (fn []
          (let [(delta r) (probe)]
            (assert.is_nil delta)
            (assert.same [:first :second] r.enabled)
            (assert.same {:x 2 :y 1} r.successor)
            (assert.are.equal :first r.action))
          (let [delta (probe (fn [form]
                               (let [d (assert (dispatch form))]
                                 (for [i 1 2]
                                   (let [a (+ i 1) b (+ i 3) old (. d a)]
                                     (tset d a (. d b))
                                     (tset d b old))))
                               form))]
            (assert.same [:action :first :second]
                         [delta.path delta.reference delta.subject]))))
    (it "detects a second assignment reading the new x"
        (fn []
          (let [delta (probe (fn [form]
                               (let [post (. (dispatch form) 3 2)]
                                 (assert (= :x (. post.y 3)))
                                 (set post.y post.x))
                               form))]
            (assert.same [:post.y 1 2] [delta.path delta.reference delta.subject]))))))

(describe "validation coverage"
  (fn []
    (local filename "examples/counter/machine.fnl")
    (local text (runner.read-file filename))
    (local src {: filename : text})
    (local m (assert (interp.parse text filename)))
    (fn bounds []
      (domain.build m (fennel.dofile "examples/counter/domain.fnl")))
    (it "retains the prefix and query for an invariant-preserving wrong reset"
        (fn []
          (let [bad (diff.emitted-backend :wrong-reset nil
                      (fn [form]
                        (let [post (. (dispatch form) 9 2)]
                          (assert (= :reset (. (dispatch form) 9 3)))
                          (assert (= 0 post.count))
                          (set post.count 1))
                        form))
                d (bounds)]
            ;; Limit two permits a counting state with count one.
            (set d.params [[2]])
            (let [r (explorer.validate src m d bad)]
              (assert.is_false r.complete?)
              (assert.same [:translation :post.count 0 1] [r.failure r.mismatch.path
                                                           r.mismatch.reference r.mismatch.subject])
              (assert.same [1 3] (icollect [_ n (ipairs r.path)] n.choice))
              (assert.are.equal :reset (. d.inputs r.query :type))
              (assert.is_nil (explorer.bad-invariant (interp.load m)
                                                      {:count 1 :limit 2 :mode :counting}))))))
    (it "checks caller data even on rejected initialization and disabled steps"
        (fn []
          (let [d (bounds)
                backend (diff.emitted-backend :writes)
                initial backend.initial
                transition backend.transition]
            (set d.params [[0] [1]])
            (set backend.initial
                 (fn [machine args]
                   (let [r (initial machine args)]
                     (when r.raised (tset args 1 3))
                     r)))
            (let [r (explorer.validate src m d backend)]
              (assert.same [:translation 1 0 3] [r.failure r.query r.mismatch.reference
                                                r.mismatch.subject])
              (assert.same [] r.path)
              (assert.are.equal 0 (. d.params 1 1)))
            (set backend.initial initial)
            (set backend.transition
                 (fn [machine pre input]
                   (let [r (transition machine pre input)]
                     (when r.raised (set input.by 1))
                     r)))
            (let [r (explorer.validate src m d backend)]
              (assert.same [:translation :input.by 0 1]
                           [r.failure r.mismatch.path r.mismatch.reference r.mismatch.subject])
              (assert.are.equal 0 (. d.inputs 1 :by))))))
    (it "counts duplicates and rejections and refuses incomplete coverage"
        (fn []
          (let [d (bounds)]
            (set d.params [[0] [1] [1]])
            (let [r (explorer.validate src m d)]
              (assert.same [true 3 1] [r.complete? r.tuples r.initials]))
            (assert.are.equal :limit (. (explorer.validate src m d nil nil 1) :failure))
            (set d.contains? (fn [_] false))
            (assert.are.equal :escape (. (explorer.validate src m d) :failure))
            (set d.params [[0]])
            (assert.is_false (. (explorer.validate src m d) :complete?)))))))

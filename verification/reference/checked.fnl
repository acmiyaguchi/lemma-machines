;; Run a machine that has a checking block. The compiled module knows nothing
;; of the block, so M.backend calls it with its own fields and puts the
;; reference interpreter's record beside its answer. Comparing that with the
;; interpreter on the whole checked machine tests the shipped decisions, not
;; the block itself. A call that an assumption leaves out is still compared,
;; against the interpreter on the shipped machine alone.
(local fennel (require :fennel))
(local diff (require :verification.replay.differential))
(local emit (require :lemma-machines.fennel))
(local interp (require :verification.reference.interpreter))
(local ir (require :lemma-machines.ir))
(local runner (require :verification.fixtures.runner))
(local wire (require :lemma-machines.wire))
(local M {})

(fn M.parse [text filename]
  "The machine to check in module `text`, or nil and a diagnostic."
  (let [(m why) (interp.parse text filename)]
    (values (and m (ir.checked m)) why)))

(fn departure [shipped checked]
  "Where checked is not shipped with a checking block added, or nil. Two files
   can go out of step, and a changed guard would otherwise look like a promise."
  (let [defs (icollect [_ m (ipairs [shipped checked])] (collect [_ h (ipairs m.helpers)] h.name h))
        fields (collect [_ f (ipairs shipped.state)] f.name true)
        calls (collect [_ i (ipairs shipped.inputs)] i.kind true)
        matched {}]
    (var same? nil)
    (fn call? [a b]
      ;; A block may take a generated helper's name first, so compare meanings.
      (let [key (.. a.name "\0" b.name)]
        (when (= nil (. matched key))
          (tset matched key true)
          (let [f (. defs 1 a.name) g (. defs 2 b.name)]
            (tset matched key (and f g (same? f.params g.params) (same? f.body g.body)))))
        (and (. matched key) (same? a.args b.args))))
    (set same? (fn [a b]
                 (if (or (not= :table (type a)) (not= :table (type b))) (= a b)
                     (and (= :call a.op) (= :call b.op)) (call? a b)
                     (accumulate [ok true k v (pairs a)] (and ok (or (= k :at) (same? v (. b k)))))
                     (accumulate [ok true k (pairs b)] (and ok (or (= k :at) (not= nil (. a k)))))
                     false)))
    (fn within? [xs ys key]
      (accumulate [ok true _ x (ipairs xs)]
        (and ok (accumulate [found false _ y (ipairs ys)]
                  (or found (and (= (. x key) (. y key)) (same? x y)))))))
    ;; Check expressions in shipped-to-checked order so helper names resolve
    ;; in the right machine. Tracking may add writes only to its own fields.
    (fn assignments? [xs ys]
      (let [written (collect [_ x (ipairs xs)] x.field true)]
        (and (within? xs ys :field)
             (accumulate [ok true _ y (ipairs ys)]
               (and ok (or (not (. fields y.field)) (. written y.field)))))))
    (fn conjuncts [g] (if (= g.op :and) g.args (and (= g.op :lit) (= g.value true)) [] [g]))
    (fn ends-with? [g h]
      (let [xs (conjuncts g) ys (conjuncts h) n (- (length xs) (length ys))]
        (faccumulate [ok (<= 0 n) i 1 (length ys)] (and ok (same? (. ys i) (. xs (+ n i)))))))
    (if (not= shipped.name checked.name) "its name"
        (not (within? shipped.state checked.state :name)) "its state"
        (not (within? shipped.inputs checked.inputs :kind)) "its inputs"
        (not (same? (or shipped.outputs []) (or checked.outputs []))) "its outputs"
        (not (same? shipped.params checked.params)) "its parameters"
        (not (and (assignments? shipped.init.fields checked.init.fields)
                  (faccumulate [ok true i 1 (length shipped.init.requires)]
                    (and ok (same? (. shipped.init.requires i) (. checked.init.requires i))))))
        "its init"
        (faccumulate [bad nil i 1 (math.max (length shipped.actions) (length checked.actions)) &until bad]
          (let [a (. shipped.actions i) b (. checked.actions i)]
            (if a
                (when (not (and b (= a.name b.name) (= a.input b.input) (ends-with? b.guard a.guard)
                                (assignments? a.update b.update)
                                (same? (or a.emit []) (or b.emit []))))
                  (.. "action " a.name))
                ;; Extra events bypass the compiled machine entirely.
                (when (or (. calls b.input) (not (assignments? [] b.update)) (next (or b.emit [])))
                  (.. "action " b.name))))))))

(fn M.exported [filename shipped ?checked]
  "A source for machines read from portable IR. ?checked is the export that
   includes the block of `shipped`."
  (when ?checked
    (case (departure shipped ?checked)
      what (error (.. filename ": the checked export is not of this machine, since " what " differs") 0))
    (ir.pair shipped ?checked))
  {: filename : shipped :machine (or ?checked shipped)})

(fn M.load [src]
  "The machine to check of a source: a module {: filename : text}, or M.exported."
  (or src.machine (assert (M.parse src.text src.filename))))

(fn compile [m]
  (var n 0)
  (fn name [base] (set n (+ n 1)) (fennel.sym (.. "__" base "_" n)))
  (fennel.eval (fennel.view (emit.module m {:sym fennel.sym :list fennel.list
                                            :sequence fennel.sequence : name}))))

(fn own [shipped state]
  (collect [_ f (ipairs shipped.state)] f.name (. state f.name)))

(fn agree? [a b]
  "Whether two results of the shipped machine match. Both may fail to evaluate."
  (fn failed? [r] (= :evaluation (diff.failure (or r.enabled-raised r.raised))))
  (or (and (failed? a) (failed? b)) (not (diff.compare-transition a b))))

(fn M.backend [m compiled]
  "`compiled` for the checked machine m, or for a machine read from IR."
  (let [shipped (ir.shipped m)
        prepare (fn [src] (if src.shipped {:machine (compile src.shipped)} (compiled.prepare src)))]
    (if (not shipped)
        {:name compiled.name : prepare :initial compiled.initial :transition compiled.transition}
        (let [whole (interp.load m)
              part (interp.load shipped)
              calls (collect [_ i (ipairs shipped.inputs)] i.kind true)
              kept (collect [_ f (ipairs shipped.state)] f.name true)]
          (fn beside [state record]
            (each [_ f (ipairs m.state)]
              (when (not (. kept f.name)) (tset state f.name (. record f.name)))))
          ;; An assumption may leave out a call the machine accepts, but the code
          ;; must still do what the machine says. Many checked states share one
          ;; shipped state, so each such call is compared once.
          (local compared {})
          (fn left-out [handle before input]
            (let [key (.. (wire.write :trace (wire.slots shipped.state before)) (runner.view input))]
              (when (= nil (. compared key))
                (tset compared key
                      (if (agree? (interp.backend.transition part before input)
                                  (compiled.transition handle before input)) false
                          {:enabled-raised (.. m.name ": the code and the machine differ on a call that assumptions leave out")})))
              (. compared key)))
          {:name compiled.name : prepare
           :initial (fn [handle args]
                      (let [r (compiled.initial handle args)
                            want (interp.backend.initial whole args)
                            alone (interp.backend.initial part args)]
                        ;; The block may promise more about the parameters.
                        (if (and r.state want.state) (do (beside r.state want.state) r)
                            (and r.state alone.state) want
                            r)))
           :transition
           (fn [handle state input]
             (let [(ok a) (pcall interp.select whole state input)]
               (if (not (. calls input.type)) (interp.backend.transition whole state input)
                   (and ok (not a)) (or (left-out handle (own shipped state) input)
                                        {:enabled [] :raised (.. m.name ": no action accepts input " input.type)})
                   (let [r (compiled.transition handle (own shipped state) input)]
                     (when (and a r.successor)
                       (beside r.successor (interp.successor whole a state input)))
                     r))))}))))

(fn M.coverage [m domain]
  "Count what the assumptions of m leave out. An assumption narrows a check, so
   one that hides every use of an action would pass without evidence. Returns an
   observer for explorer.validate and {: starts : inputs : actions}, where each
   entry has the calls offered and excluded; nil when m has no block."
  (case (ir.shipped m)
    shipped
    (let [h (interp.load shipped)
          none #(collect [_ x (ipairs $1)] (. x $2) {:offered 0 :excluded 0})
          counts {:starts {:offered 0 :excluded 0} :inputs (none m.inputs :kind)
                  :actions (none m.actions :name)}]
      (fn add [entry what] (tset entry what (+ 1 (. entry what))))
      (values (fn [state i observation]
                (if (not state)
                    (if observation.state (add counts.starts :offered)
                        (. (interp.backend.initial h (. domain.params i)) :state)
                        (add counts.starts :excluded))
                    (let [input (. domain.inputs i)]
                      (if (< 0 (length observation.enabled))
                          (do (add (. counts.inputs input.type) :offered)
                              (add (. counts.actions (. observation.enabled 1)) :offered))
                          (case (interp.select h (own shipped state) input)
                            a (do (add (. counts.inputs input.type) :excluded)
                                  (add (. counts.actions a.name) :excluded)))))))
              counts))))

M

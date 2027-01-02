;; Emit ordinary Fennel forms for a machine IR (lemma-machines.ir): an
;; initializer, a deterministic step function and an enabled-actions probe.
;; The existing Fennel compiler then produces Lua 5.4, so there is no Lua
;; printer and no IR interpreter at run time.
;;
;; The caller supplies AST builders, so the same emitter serves the macro
;; (whose builders mint gensyms for every local it binds) and standalone
;; tooling:
;;   {: sym : list : sequence :name (fn [base] symbol) : lazy}
;;
;; A value the source names with let is one node used in several places. It is
;; computed once per guard or step. With lazy it is computed on first use, so
;; an overflow in a value nobody needs is not reported. Otherwise it is
;; computed first, since native operations on valid data cannot fail.
;;
;; Generated code reads one snapshot: every successor field is computed from
;; the unchanged pre-state, fields an action does not mention are copied, and
;; a fresh table is returned, so a step never mutates its argument.
;; A queue is an ordinary Lua list. A step that changes one returns a copy, and
;; an unchanged queue is the same list in both states. Nothing here limits its
;; length: that bound belongs to the checkers' domains.
;; A machine that declares outputs also returns the list its action emits,
;; computed from that same snapshot before anything is returned.

(local ir (require :lemma-machines.ir))
(local M {})

;; Lua allows 200 locals and about 250 registers per function. Beyond this
;; many values, generated code keeps them in a table instead.
(local MANY 40)

(fn standalone-forms [bindings exports helpers b initial]
  "Select reachable runtime definitions and emit top-level module forms."
  (let [{: sym : list} b
        definitions {} needed {} order [] forms []
        selected {:initial initial :step exports.step}]
    (each [_ name (ipairs (or b.exports []))]
      (tset selected name (. helpers name)))
    (for [i 1 (length bindings) 2]
      (let [name (. bindings i)]
        (tset definitions (tostring name) (. bindings (+ i 1)))
        (table.insert order name)))
    (var visit nil)
    (set visit (fn [x]
      (if (b.sym? x)
          (let [name (tostring x) value (. definitions name)]
            (when (and value (not (. needed name)))
              (tset needed name true)
              (visit value)))
          (= :table (type x))
          (each [k v (pairs x)] (visit k) (visit v)))))
    (visit selected)
    (each [_ name (ipairs order)]
      (when (. needed (tostring name))
        (let [value (. definitions (tostring name))]
          (table.insert forms
            (if (and (b.list? value) (= :fn (tostring (. value 1))))
                (list (sym :fn) name (table.unpack value 2))
                (list (sym :local) name value))))))
    ;; Give the wrapper a fresh name; it preserves output arity.
    (let [step-name (b.name :public-step)
          step-form selected.step]
      (table.insert forms (list (sym :fn) step-name (table.unpack step-form 2)))
      (tset selected :step step-name))
    (table.insert forms selected)
    forms))

(fn M.module [m b]
  (let [{: sym : list : sequence} b
        state (b.name :state)
        input (b.name :input)
        default (b.name :default)
        helpers {}
        dot (sym ".")
        lazy (b.name :lazy)]
    (var bound {})
    (var expr nil)
    (var sharing nil)
    (local bindings [])
    (local queue-functions {})

    (fn queue-function [op]
      "The one copying function for push or remove, defined when first used."
      (when (not (. queue-functions op))
        (let [name (b.name op)
              q (b.name :queue)
              x (b.name :item)
              n (b.name :size)
              out (b.name :out)
              move (sym :table.move)
              after (list (sym "+") x 1)]
          (tset queue-functions op name)
          (table.insert bindings name)
          (table.insert bindings
            (if (= op :push)
                (list (sym :fn) (sequence q x)
                      (list (sym :let) (sequence n (list (sym :length) q)
                                                 out (list move q 1 n 1 (sequence)))
                            (list (sym :tset) out (list (sym "+") n 1) x)
                            out))
                (list (sym :fn) (sequence q x)
                      (list (sym :let) (sequence n (list (sym :length) q))
                            (list (sym :if)
                                  (list (sym :or) (list (sym :<) x 1) (list (sym :>) x n)) q
                                  (list move q after n x
                                        (list move q 1 (list (sym "-") x 1) 1 (sequence))))))))))
      (. queue-functions op))

    (fn find-function [e]
      "A loop for one find, defined before the function that needs it."
      (when (not (. queue-functions e))
        (let [name (b.name :find)
              q (b.name :queue)
              x (b.name :item)
              k (b.name :index)
              at (b.name :at)
              vars (collect [_ p (ipairs e.params)] p.name (b.name p.name))
              arguments (icollect [_ p (ipairs e.params)] (. vars p.name))
              of (. e.args 1 :type :of)]
          (if (= of.kind :record)
              (each [_ f (ipairs of.fields)] (tset vars (.. e.item "." f.name) (list dot x f.name)))
              (tset vars e.item x))
          (let [outer bound
                _ (set bound {})
                body (sharing [e.body] vars #(expr e.body vars))]
            (set bound outer)
            (tset queue-functions e name)
            (table.insert bindings name)
            (table.insert bindings
              (list (sym :fn) (sequence q (table.unpack arguments))
                    (list (sym :var) at 0)
                    (list (sym :each) (sequence k x (list (sym :ipairs) q)
                                                (sym :&until) (list (sym :not=) at 0))
                          (list (sym :when) body (list (sym :set) at k)))
                    at)))))
      (. queue-functions e))

    (fn compute [e vars]
      (case e.op
        :lit e.value
        :none (sym :nil)
        :some (expr e.arg vars)
        :state (list dot state e.field)
        :input (list dot input e.field)
        :var (or (. vars e.name) (error (.. "unbound " e.name)))
        :default (list default (expr (. e.args 1) vars)
                       (expr (. e.args 2) vars))
        :some? (list (sym :not=) (sym :nil) (expr (. e.args 1) vars))
        :call (list (. helpers e.name)
                    (table.unpack (icollect [_ a (ipairs e.args)] (expr a vars))))
        :queue (sequence)
        :push (let [of e.type.of]
                (list (queue-function :push) (expr (. e.args 1) vars)
                      (if (= of.kind :record)
                          (collect [i f (ipairs of.fields)]
                            (let [a (. e.args (+ i 1))]
                              (when (not= a.op :none) (values f.name (expr a vars)))))
                          (expr (. e.args 2) vars))))
        :remove (list (queue-function :remove) (expr (. e.args 1) vars) (expr (. e.args 2) vars))
        :item (let [[q i] (icollect [_ a (ipairs e.args)] (expr a vars))]
                (if e.field (list (sym "?.") q i e.field) (list dot q i)))
        :find (list (find-function e)
                    (table.unpack (icollect [_ a (ipairs e.args)] (expr a vars))))
        op (list (sym op)
                 (table.unpack (icollect [_ a (ipairs e.args)] (expr a vars))))))
    (set expr (fn [e vars]
                (case (. bound e)
                  use (use)
                  _ (compute e vars))))

    (set sharing (fn [roots vars build]
      "build's form, inside bindings for the nodes `roots` use repeatedly."
      (let [order (ir.shared roots)
            outer bound]
        (if (= 0 (length order)) (build)
            (let [many (> (length order) MANY)
                  slots (b.name :shared)
                  bindings (if many [slots {}] [])
                  body [(sym :let)]]
              (set bound {})
              (local fills [])
              (each [k e (ipairs order)]
                (let [value (compute e vars)
                      value (if b.lazy (list lazy (list (sym :fn) (sequence) value)) value)
                      place (if many (list dot slots k) (b.name :shared))]
                  (if many
                      (table.insert fills (list (sym :do) (list (sym :tset) slots k value)))
                      (do (table.insert bindings place)
                          (table.insert bindings value)))
                  (tset bound e #(if b.lazy (list place) many (list dot slots k) place))))
              (table.insert body (sequence (table.unpack bindings)))
              (each [_ f (ipairs fills)] (table.insert body f))
              (table.insert body (build))
              (set bound outer)
              (list (table.unpack body)))))))

    (fn record [fields value]
      "A fresh table with value(field) for each {: name : leaf}."
      (let [out {}
            hard (icollect [_ f (ipairs fields)] (when (not f.leaf) f))]
        (if (<= (length hard) MANY)
            (do (each [_ f (ipairs fields)] (tset out f.name (value f)))
                out)
            (let [t (b.name :record)
                  body [(sym :let) (sequence t out)]]
              (each [_ f (ipairs fields)]
                (if f.leaf (tset out f.name (value f))
                    (table.insert body (list (sym :do)
                                             (list (sym :tset) t f.name (value f))))))
              (table.insert body t)
              (list (table.unpack body))))))

    (fn leaf? [e] (not (or e.args e.arg)))

    ;; A guard that shares values is a function in this table, because a let
    ;; inside a long conditional chain would nest too deeply for Lua.
    (local guards (b.name :guards))
    (local guard-functions [])
    (each [_ a (ipairs m.actions)]
      (when (< 0 (length (ir.shared [a.guard])))
        (table.insert guard-functions a)
        (tset guard-functions a (length guard-functions))))

    (fn guard [a]
      (list (sym :and) (list (sym "=") (list dot input :type) a.input)
            (case (. guard-functions a)
              k (list (list dot guards k) state input)
              _ (expr a.guard {}))))

    (fn successor [a]
      (let [given (collect [_ f (ipairs a.update)] f.field f.value)]
        (record (icollect [_ f (ipairs m.state)]
                  (let [v (. given f.name)] {:name f.name :value v :leaf (or (not v) (leaf? v))}))
                #(if $1.value (expr $1.value {}) (list dot state $1.name)))))

    (fn emitted [a]
      (fn output [e]
        (let [out {:type e.kind}]
          (each [_ f (ipairs e.fields)]
            (when (not= f.value.op :none)
              (tset out f.field (expr f.value {}))))
          out))
      (if (accumulate [fixed true _ e (ipairs a.emit)] (and fixed (not e.when)))
          (sequence (table.unpack (icollect [_ e (ipairs a.emit)] (output e))))
          (let [out (b.name :outputs)
                body [(sym :let) (sequence out (sequence))]]
            (each [_ e (ipairs a.emit)]
              (let [add (list (sym :table.insert) out (output e))]
                (table.insert body (list (sym :do)
                                         (if e.when (list (sym :when) (expr e.when {}) add) add)))))
            (table.insert body out)
            (list (table.unpack body)))))

    (fn result [a]
      "The successor, action name and any outputs, from one snapshot."
      (let [roots (icollect [_ f (ipairs a.update)] f.value)]
        (each [_ e (ipairs (or a.emit []))]
          (when e.when (table.insert roots e.when))
          (each [_ f (ipairs e.fields)] (table.insert roots f.value)))
        (sharing roots {}
          #(if m.outputs
               (list (sym :values) (successor a) a.name (emitted a))
               (list (sym :values) (successor a) a.name)))))

    (do
      (table.insert bindings default)
      (table.insert bindings
                    (list (sym :fn) (sequence (sym :v) (sym :d))
                          (list (sym :if) (list (sym "=") (sym :v) (sym :nil))
                                (sym :d) (sym :v))))
      (when b.lazy
        (let [f (b.name :f) done (b.name :done) value (b.name :value)]
          (table.insert bindings lazy)
          (table.insert bindings
                        (list (sym :fn) (sequence f)
                              (list (sym :var) done false)
                              (list (sym :var) value (sym :nil))
                              (list (sym :fn) (sequence)
                                    (list (sym :when) (list (sym :not) done)
                                          (list (sym :set) value (list f))
                                          (list (sym :set) done true))
                                    value)))))
      (each [_ h (ipairs m.helpers)]
        (let [hs (b.name h.name)
              params (collect [_ p (ipairs h.params)] p.name (b.name p.name))
              ;; Before the helper is bound, since a find in it adds a binding.
              body (sharing [h.body] params #(expr h.body params))]
          (table.insert bindings hs)
          (table.insert bindings
                        (list (sym :fn)
                              (sequence (table.unpack (icollect [_ p (ipairs h.params)]
                                                        (. params p.name))))
                              body))
          (tset helpers h.name hs)))
      (when (< 0 (length guard-functions))
        (let [functions (icollect [_ a (ipairs guard-functions)]
                          (list (sym :fn) (sequence state input)
                                (sharing [a.guard] {} #(expr a.guard {}))))]
          (table.insert bindings guards)
          (table.insert bindings (sequence (table.unpack functions)))))
      (let [params (collect [_ p (ipairs m.params)] p.name (b.name p.name))
            init-body [(sym :fn)
                       (sequence (table.unpack (icollect [_ p (ipairs m.params)]
                                                 (. params p.name))))]]
        (each [i r (ipairs m.init.requires)]
          (table.insert init-body
                        (list (sym :assert) (sharing [r] params #(expr r params))
                              (.. m.name ": init requirement " i " failed"))))
        (table.insert init-body
                      (sharing (icollect [_ f (ipairs m.init.fields)] f.value) params
                        (fn []
                          (record (icollect [_ f (ipairs m.init.fields)]
                                    {:name f.field :value f.value :leaf (leaf? f.value)})
                                  #(expr $1.value params)))))
        (let [initial (b.name :initial)
              step (b.name :step)
              enabled (b.name :enabled)
              out (b.name :out)
              dispatch [(sym :if)]]
          (each [_ a (ipairs m.actions)]
            (table.insert dispatch (guard a))
            (table.insert dispatch (result a)))
          (table.insert dispatch
                        (list (sym :error)
                              (list (sym "..")
                                    (.. m.name ": no action accepts input ")
                                    (list (sym :tostring)
                                          (list dot input :type)))))
          (table.insert bindings initial)
          (table.insert bindings (list (table.unpack init-body)))
          (table.insert bindings step)
          (table.insert bindings
                        (list (sym :fn) (sequence state input)
                              (list (table.unpack dispatch))))
          (let [probe [(sym :let) (sequence out (sequence))]]
            (each [_ a (ipairs m.actions)]
              (table.insert probe
                            (list (sym :when) (guard a)
                                  (list (sym :table.insert) out a.name))))
            (table.insert probe out)
            (table.insert bindings enabled)
            (table.insert bindings
                          (list (sym :fn) (sequence state input)
                                (list (table.unpack probe)))))
          (let [exports {:name m.name
                 :initial initial
                 :step-with-action step
                 :step (list (sym :fn) (sequence state input)
                             (if m.outputs
                                 (let [post (b.name :post)
                                       action (b.name :_action)
                                       outputs (b.name :outputs)]
                                   (list (sym :let)
                                         (sequence (list post action outputs)
                                                   (list step state input))
                                         (list (sym :values) post outputs)))
                                 (list (sym :pick-values) 1 (list step state input))))
                 :enabled enabled
                 :actions (sequence (table.unpack (icollect [_ a (ipairs m.actions)]
                                                    a.name)))}]
            (each [_ name (ipairs (or b.exports []))]
              (when (not (ir.declared-helper? m name))
                (error (.. m.name ": no shipped helper " (tostring name)) 0))
              (tset exports name (. helpers name)))
            (if (not b.standalone)
                (list (sym :let) (sequence (table.unpack bindings)) exports)
                (standalone-forms bindings exports helpers b initial))))))))

M

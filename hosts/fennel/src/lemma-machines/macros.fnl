;; (defmachine name statement...) — elaborate a restricted machine definition
;; at compile time and expand to a table {: name : initial : step : enabled
;; : actions}. See docs/machine-language.md. Unexpanded forms are checked
;; against a closed set of operations first, so nothing inside them runs at
;; compile time.
;;
;; (defmachine-checked name statement...) expands to the same API with the
;; language's defined arithmetic: it validates every argument and reports
;; overflow. Import it under the name defmachine to keep one source form:
;;   (import-macros {:defmachine-checked defmachine} :lemma-machines.macros)
;;
;; (machine-ir name statement...) expands to the normalized IR as a data
;; literal instead, so tests can compare the macro's view of a machine with
;; standalone tooling (verification/machines/gen.fnl).

(local ir (require :lemma-machines.ir))
(local emit (require :lemma-machines.fennel))

(fn elaborate [name stmts]
  (let [checker (ir.new {: sym? : list? : sequence?})]
    (checker.elaborate name stmts)))

(fn defmachine [name ...]
  (emit.module (elaborate name [...]) {: sym : list : sequence :name gensym}))

(fn literal [x]
  (if (not= :table (type x)) x (not= nil (. x 1))
      (sequence (table.unpack (icollect [_ v (ipairs x)]
                                (literal v))))
      (collect [k v (pairs x)] k (literal v))))

(fn machine-ir [name ...]
  (literal (elaborate name [...])))

;; Types as data for the generated validator, with the text it reports.
(var field-table nil)
(set field-table (fn [fields]
  (collect [_ f (ipairs fields)]
    f.name (let [optional (= f.type.kind :option)
                 t (if optional f.type.of f.type)]
             {:kind t.kind : optional :text (ir.type-string f.type)
              :item (when (= t.kind :queue) (. (field-table [{:name :item :type t.of}]) :item))
              :fields (when (= t.kind :record) (field-table t.fields))
              :values (when t.values
                        (collect [_ v (ipairs t.values)] v true))}))))

(fn defmachine-checked [name ...]
  (let [m (elaborate name [...])
        add (gensym :add)
        sub (gensym :sub)
        body (emit.module m {:sym #(case $1 "+" add "-" sub _ (sym $1))
                             : list : sequence :name gensym :lazy true})
        params (icollect [_ p (ipairs m.params)] (. (field-table [p]) p.name))
        names (icollect [_ p (ipairs m.params)] p.name)
        inputs (collect [_ i (ipairs m.inputs)] i.kind (field-table i.fields))]
    `(let [name# ,m.name
           state# ,(field-table m.state)
           inputs# ,inputs
           params# ,(sequence (table.unpack params))
           names# ,(sequence (table.unpack names))
           shown# {:__tostring (fn [e#] e#.message)}
           fail# (fn [failure# detail#]
                   (error (setmetatable {:failure failure#
                                         :message (.. name# ": " detail#)} shown#) 0))
           overflow# (fn [] (fail# :evaluation "integer overflow"))
           ,add (fn [a# b#]
                  (when (or (and (> b# 0) (> a# (- math.maxinteger b#)))
                            (and (< b# 0) (< a# (- math.mininteger b#))))
                    (overflow#))
                  (+ a# b#))
           ,sub (fn [a# b#]
                  (when (or (and (< b# 0) (> a# (+ math.maxinteger b#)))
                            (and (> b# 0) (< a# (+ math.mininteger b#))))
                    (overflow#))
                  (- a# b#))
           fits# (fn fit# [t# v#]
                   (if (= v# nil) t#.optional
                       (= t#.kind :queue)
                       (and (= :table (type v#))
                            (= (length v#) (accumulate [n# 0 _# (pairs v#)] (+ n# 1)))
                            (accumulate [ok# true _# x# (ipairs v#)] (and ok# (fit# t#.item x#))))
                       (= t#.kind :record)
                       (and (= :table (type v#))
                            (accumulate [ok# true k# f# (pairs t#.fields)] (and ok# (fit# f# (. v# k#))))
                            (accumulate [ok# true k# (pairs v#)] (and ok# (not= nil (. t#.fields k#)))))
                       (= t#.kind :int) (= :integer (math.type v#))
                       (= t#.kind :bool) (= :boolean (type v#))
                       (and (= :string (type v#))
                            (or (= t#.kind :str) (= true (. t#.values v#))))))
           check# (fn [what# field# t# v#]
                    (when (not (fits# t# v#))
                      (fail# :malformed (.. what# " " field# " expects " t#.text))))
           record# (fn [what# fields# row# tag#]
                     (when (not= :table (type row#))
                       (fail# :malformed (.. what# " is not a table")))
                     (each [k# t# (pairs fields#)]
                       (check# (.. what# " field") k# t# (. row# k#)))
                     (each [k# (pairs row#)]
                       (when (not (or (. fields# k#) (= k# tag#)))
                         (fail# :malformed (.. what# " has undeclared field "
                                               (tostring k#))))))
           ;; Arguments are valid here, so only these failures remain.
           finish# (fn [input# ok# ...]
                     (if ok# ...
                         (let [err# ...
                               text# (tostring err#)
                               requirement# (string.match text# "init requirement %d+ failed$")]
                           (if (= :table (type err#)) (error err# 0)
                               requirement# (fail# :requirement requirement#)
                               (and input# (string.find text# ": no action accepts input " 1 true))
                               (fail# :disabled (.. "no action accepts input " input#.type))
                               (fail# :evaluation text#)))))
           api# ,body
           checked# (fn [op#]
                      (fn [s# i#]
                        (record# :state state# s#)
                        (when (not= :table (type i#))
                          (fail# :malformed "input is not a table"))
                        (let [fields# (and (= :string (type i#.type)) (. inputs# i#.type))]
                          (when (not fields#)
                            (fail# :malformed (.. "unknown input " (tostring i#.type))))
                          (record# :input fields# i# :type))
                        (finish# i# (pcall op# s# i#))))]
       {:name name#
        :initial (fn [...]
                   (when (> (select "#" ...) (length params#))
                     (fail# :malformed "too many parameters"))
                   (each [k# t# (ipairs params#)]
                     (let [v# (select k# ...)] (check# :parameter (. names# k#) t# v#)))
                   (finish# nil (pcall api#.initial ...)))
        :step (checked# api#.step)
        :step-with-action (checked# api#.step-with-action)
        :enabled (checked# api#.enabled)
        :actions api#.actions})))

{: defmachine : defmachine-checked : machine-ir}

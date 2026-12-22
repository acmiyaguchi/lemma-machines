;; Print machines as Hy source beside the IR the Fennel elaborator gives them,
;; for surfaces.py. Arguments: how many random machines, a seed, source files.
(local f (require :fennel))
(set f.path (.. "./hosts/fennel/src/?.fnl;./?.fnl;" f.path))
(set f.macro-path (.. "./hosts/fennel/src/?.fnl;" f.macro-path))
(local ir (require :lemma-machines.ir))
(local wire (require :lemma-machines.wire))
(local runner (require :verification.fixtures.runner))
(local random (require :hosts.fennel.tests.random_source))
(local checker (ir.new {:sym? f.sym? :list? f.list? :sequence? f.sequence?}))

(fn hy [x]
  "The same form in Hy's syntax."
  (fn all [open xs close] (.. open (table.concat (icollect [_ y (ipairs xs)] (hy y)) " ") close))
  (if (f.sym? x) (let [s (tostring x)] (if (= s :nil) :None s))
      (f.list? x) (all "(" x ")")
      (f.sequence? x) (all "[" x "]")
      (= :table (type x)) (.. "{" (table.concat (icollect [k v (pairs x)] (.. (hy (tostring k)) " " (hy v))) " ") "}")
      (= :string (type x)) (.. "\"" (x:gsub "[\"\\]" "\\%0") "\"")
      (= true x) :True (= false x) :False
      (tostring x)))

(fn shipped [form]
  "The form without its checking block, which only Fennel reads so far."
  (f.list (table.unpack (icollect [_ x (ipairs form)]
                          (when (not (and (f.list? x) (= :checking (tostring (. x 1))))) x)))))

(fn show [name form]
  (let [(ok m) (pcall checker.elaborate-form form)]
    (print name)
    (print (pick-values 1 (string.gsub (hy (shipped form)) "\n" " ")))
    (print (if ok (wire.write :ir (ir.strip-locations m))
               (.. "rejected " (string.gsub (tostring m) "\n" " "))))))

(fn machines [text filename]
  (icollect [_ form (f.parser text filename)]
    (when (and (f.list? form) (= :defmachine (tostring (. form 1)))) form)))

(let [[count seed & files] arg]
  (math.randomseed (tonumber seed))
  (for [i 1 (tonumber count)]
    (show (.. "random " i) (. (machines (random.source (random.generator)) "random.fnl") 1)))
  (each [_ path (ipairs files)]
    (if (path:match "invalid%.fnl$")
        (each [_ c (ipairs (. (f.dofile path) :cases))]
          (let [(ok forms) (pcall machines c.source path)]
            (when (and ok (. forms 1)) (show c.id (. forms 1)))))
        (each [_ form (ipairs (machines (runner.read-file path) path))] (show path form)))))

;; Check the raw declaration during expansion. Only normalized data reaches
;; the runtime where the backend constructs the executable functions.
(defmacro defmachine [name #* body]
  (import lemma.frontend [elaborate])
  (import lemma.codec [write])
  (setv text (write "ir" (elaborate `(defmachine ~name ~@body))))
  `(do
     (import lemma.backend [Machine])
     (import lemma.codec [read])
     (Machine (read "ir" ~text))))

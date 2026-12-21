;; Run one or more example families, timing local search and witness replay.
(local fennel (require :fennel))
(set fennel.path (.. "./hosts/fennel/src/?.fnl;./?.fnl;" fennel.path))
(set fennel.macro-path (.. "./hosts/fennel/src/?.fnl;" fennel.macro-path))
(each [_ name (ipairs (if (> (length arg) 0) arg [:queens :commit :klotski :paxos :chord]))]
  (let [start (os.clock)
        example (require (if (= name :turn) :examples.turn.run (= name :chord) :examples.chord.main (.. "examples." name)))]
    (example.run)
    (print (string.format "%s %.3fs CPU" name (- (os.clock) start)))))

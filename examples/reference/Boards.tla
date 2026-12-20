---- MODULE Boards ----
EXTENDS Queens, TLC
Observe == IF todo = {} THEN
              \A q \in sols : PrintT(1000*q[1] + 100*q[2] + 10*q[3] + q[4])
           ELSE TRUE
====

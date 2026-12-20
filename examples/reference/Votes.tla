---- MODULE Votes ----
EXTENDS Paxos, TLC
Digit(a,b) == IF <<b,0>> \in votes[a] THEN 1
              ELSE IF <<b,1>> \in votes[a] THEN 2 ELSE 0
Chosen(v) == \E b \in Ballot, q \in Quorum : \A a \in q : <<b,v>> \in votes[a]
Observe == PrintT(Digit(1,0) + 3*Digit(2,0) + 9*Digit(3,0)
                  + 27*Digit(1,1) + 81*Digit(2,1) + 243*Digit(3,1)
                  + (IF Chosen(0) THEN 729 ELSE 0)
                  + (IF Chosen(1) THEN 1458 ELSE 0))
Agreement == ~(Chosen(0) /\ Chosen(1))
====

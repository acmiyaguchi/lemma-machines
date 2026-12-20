---- MODULE Decisions ----
EXTENDS TwoPhase, TLC, Naturals
Code(x) == CASE x = "working" -> 0 [] x = "prepared" -> 1
                [] x = "committed" -> 2 [] x = "aborted" -> 3
Consistent == TC!TCConsistent
Observe == PrintT(4 * Code(rmState[1]) + Code(rmState[2]))
====

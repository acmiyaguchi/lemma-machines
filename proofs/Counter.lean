-- Independent mathematical step specification for the Rattle experiment.
import Std

namespace Counter

structure State where
  count : Nat
  limit : Nat
  stopped : Bool
  note : Option String

inductive Input where
  | add (byAmount : Nat)
  | stop (why : Option String)
  | reset

inductive Action where
  | below | cap | stop | reset

abbrev Outcome := Option (Action × State)

def spec (s : State) : Input → Outcome
  | .add n =>
    if s.stopped || n == 0 then none
    else if s.count + n ≥ s.limit then
      some (.cap, ⟨s.limit, s.limit, true, some "limit"⟩)
    else some (.below, {s with count := s.count + n})
  | .stop why =>
    if s.stopped then none else some (.stop, {s with stopped := true, note := why})
  | .reset =>
    if s.stopped then some (.reset, ⟨0, s.limit, false, none⟩) else none

def step (s : State) (i : Input) : Outcome :=
  match s.stopped, i with
  | false, .add n =>
    if n = 0 then none
    else if n < s.limit - s.count then some (.below, {s with count := s.count + n})
    else some (.cap, {s with count := s.limit, stopped := true, note := some "limit"})
  | false, .stop why => some (.stop, {s with stopped := true, note := why})
  | true, .reset => some (.reset, {s with count := 0, stopped := false, note := none})
  | _, _ => none

theorem agrees (s : State) (i : Input) : step s i = spec s i := by
  cases s with
  | mk count limit stopped note =>
    cases stopped <;> cases i <;> simp [step, spec]
    split
    · rfl
    · split <;> split <;> first | rfl | omega

#print axioms agrees
end Counter

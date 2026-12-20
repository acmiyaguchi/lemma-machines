-- A typed fragment with integer fields and a stack machine target.
import Std

abbrev Env := String → Int

inductive Expr : Type → Type 1 where
  | num : Int → Expr Int
  | flag : Bool → Expr Bool
  | field : String → Expr Int
  | sub : Expr Int → Expr Int → Expr Int
  | lt : Expr Int → Expr Int → Expr Bool
  | cond : Expr Bool → Expr α → Expr α → Expr α

def eval (ρ : Env) : Expr α → α
  | .num n => n
  | .flag b => b
  | .field f => ρ f
  | .sub x y => eval ρ x - eval ρ y
  | .lt x y => decide (eval ρ x < eval ρ y)
  | .cond p x y => if eval ρ p then eval ρ x else eval ρ y

inductive Code : Type → Type → Type 1 where
  | push : α → Code σ (α × σ)
  | load : String → Code σ (Int × σ)
  | minus : Code (Int × Int × σ) (Int × σ)
  | less : Code (Int × Int × σ) (Bool × σ)
  | seq : Code σ τ → Code τ υ → Code σ υ
  | branch : Code σ τ → Code σ τ → Code (Bool × σ) τ

def run (ρ : Env) : Code σ τ → σ → τ
  | .push v, s => (v, s)
  | .load f, s => (ρ f, s)
  | .minus, (y, x, s) => (x - y, s)
  | .less, (y, x, s) => (decide (x < y), s)
  | .seq a b, s => run ρ b (run ρ a s)
  | .branch a b, (p, s) => if p then run ρ a s else run ρ b s

def compile {σ : Type} : Expr α → Code σ (α × σ)
  | .num n => .push n
  | .flag b => .push b
  | .field f => .load f
  | .sub x y => .seq (compile x) (.seq (compile y) .minus)
  | .lt x y => .seq (compile x) (.seq (compile y) .less)
  | .cond p x y => .seq (compile p) (.branch (compile x) (compile y))

theorem preservation (ρ : Env) (e : Expr α) (s : σ) :
    run ρ (compile e) s = (eval ρ e, s) := by
  induction e generalizing σ <;> simp_all [compile, run, eval]
  split <;> rfl

def below : Expr Bool :=
  .cond (.lt (.num 0) (.field "by"))
    (.lt (.field "by") (.sub (.field "limit") (.field "count"))) (.flag false)

example : run (fun f => if f = "limit" then 4 else 2) (compile below) () = (false, ()) := by
  rw [preservation]
  decide

#print axioms preservation

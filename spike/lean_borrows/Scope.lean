import BorrowModel

/-!
Synchronous resource scope over a modeled effectful body. This proves cleanup
on ordinary success/error returns, not panic unwinding or cancellation.
Acquisition has already succeeded when this scope starts.
-/

open Std.WP Lean.Order BorrowModel
set_option experimental.vcgen true

namespace BorrowScope

structure State where
  memory : Memory
  releases : Nat

inductive BodyError where
  | bodyFault
  | denied
  deriving DecidableEq, Repr

abbrev Program (α : Type) := EStateM BodyError State α

def releasedStatus : ReleasePolicy → Status
  | .free => .freed
  | .pool => .pooled

def close (policy : ReleasePolicy) (s : State) : State :=
  { memory := release policy s.memory, releases := s.releases + 1 }

def cleanup (policy : ReleasePolicy) : Program Unit := do
  modify (close policy)

@[spec] theorem cleanup_spec (policy : ReleasePolicy) (before : State) :
    ⦃fun s => s = before⦄ cleanup policy
    ⦃fun _ s => s = close policy before⦄ := by
  vcgen [cleanup]
  simp_all

/-- Catch the body alone, so cleanup is not inside its own error handler.
The caller's cleanup contract must rule out a returned cleanup error. -/
def ensure (body : Program α) (cleanupAction : Program Unit) : Program α := do
  let result ← try
    let value ← body
    pure (Except.ok value)
  catch error =>
    pure (Except.error error)
  cleanupAction
  match result with
  | .ok value => pure value
  | .error error => throw error

/-- A small effectful body changes a cell before either producing its scalar
result or returning an error. It never calls cleanup. -/
def writeThenBody (fail : Bool) (v : View) (i value : Nat) : Program Nat := do
  let s ← get
  if CanWrite s.memory v i then
    set { s with memory := store s.memory i value }
    if fail then throw .bodyFault else return value
  else
    throw .denied

def scopeProgram (policy : ReleasePolicy) (fail : Bool) (v : View) (i value : Nat) : Program Nat :=
  ensure (writeThenBody fail v i value) (cleanup policy)

def BodyPost (i value : Nat) (s : State) : Prop :=
  s.memory.status = .live ∧ s.releases = 0 ∧ s.memory.cells i = value

theorem body_preserves_lease_spec (fail : Bool) (v : View) (i value : Nat) :
    ⦃fun s => s.releases = 0 ∧ CanWrite s.memory v i⦄
      writeThenBody fail v i value
    ⦃fun result s => result = value ∧ fail = false ∧ BodyPost i value s;
      fun error s => error = .bodyFault ∧ fail = true ∧ BodyPost i value s⦄ := by
  vcgen [writeThenBody]
  all_goals simp_all [BodyPost, CanWrite, Valid, store]

def ClosedPost (policy : ReleasePolicy) (i value : Nat) (s : State) : Prop :=
  s.releases = 1 ∧ s.memory.status = releasedStatus policy ∧ s.memory.cells i = value

/-- Both outcomes preserve the body's result/error and its completed write.
The release counter proves exactly one cleanup from an initial zero count. -/
theorem scoped_spec (policy : ReleasePolicy) (fail : Bool) (v : View) (i value : Nat) :
    ⦃fun s => s.releases = 0 ∧ CanWrite s.memory v i⦄
      scopeProgram policy fail v i value
    ⦃fun result s => result = value ∧ fail = false ∧ ClosedPost policy i value s;
      fun error s => error = .bodyFault ∧ fail = true ∧ ClosedPost policy i value s⦄ := by
  vcgen [scopeProgram, ensure, writeThenBody, cleanup, tryCatch]
  all_goals cases policy <;> simp_all [ClosedPost, close, releasedStatus, release,
    CanWrite, Valid, store]

/-- A caller may replace cleanup only with an implementation of this contract.
It may not throw, skip or duplicate release, or change the completed body data.
The policy is explicit; pooling need not physically deallocate the allocation. -/
structure VerifiedRelease (policy : ReleasePolicy) where
  action : Program Unit
  correct : ∀ before : State,
    ⦃fun s => s = before⦄ action ⦃fun _ s => s = close policy before⦄

def nativeRelease (policy : ReleasePolicy) : VerifiedRelease policy :=
  ⟨cleanup policy, cleanup_spec policy⟩

def scopedWith (chosen : VerifiedRelease policy) (fail : Bool)
    (v : View) (i value : Nat) : Program Nat :=
  ensure (writeThenBody fail v i value) chosen.action

theorem caller_release_spec (policy : ReleasePolicy) (chosen : VerifiedRelease policy)
    (fail : Bool) (v : View) (i value : Nat) :
    ⦃fun s => s.releases = 0 ∧ CanWrite s.memory v i⦄
      scopedWith chosen fail v i value
    ⦃fun result s => result = value ∧ fail = false ∧ ClosedPost policy i value s;
      fun error s => error = .bodyFault ∧ fail = true ∧ ClosedPost policy i value s⦄ := by
  vcgen [scopedWith, ensure, writeThenBody, chosen.correct, tryCatch]
  all_goals cases policy <;> simp_all [ClosedPost, close, releasedStatus, release,
    CanWrite, Valid, store]

end BorrowScope

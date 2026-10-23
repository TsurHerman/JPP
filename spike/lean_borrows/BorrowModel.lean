import Std.WP
import Std.Tactic.Do

/-!
An isolated, single-allocation model for the Lean borrowing experiment.

The views describe half-open intervals in one allocation. `ExclusivePair` is
the permission obligation for using two mutable views together; it is not a
general alias analysis or a proof that arbitrary Zig pointers have these
footprints. Similarly, result footprints below are part of the model's input.
There are no custom axioms and no admitted proofs.
-/

open Std.WP Lean.Order
set_option experimental.vcgen true

namespace BorrowModel

abbrev AllocationId := Nat
abbrev LeaseId := Nat

inductive Status where
  | live
  | freed
  | pooled
  deriving DecidableEq, Repr

inductive ReleasePolicy where
  | free
  | pool
  deriving DecidableEq, Repr

structure Memory where
  allocation : AllocationId
  lease : LeaseId
  size : Nat
  cells : Nat → Nat
  status : Status

structure View where
  allocation : AllocationId
  lease : LeaseId
  start : Nat
  stop : Nat
  deriving DecidableEq, Repr

def Contains (v : View) (i : Nat) : Prop := v.start ≤ i ∧ i < v.stop

def Valid (m : Memory) (v : View) : Prop :=
  m.status = .live ∧ v.allocation = m.allocation ∧ v.lease = m.lease ∧
    v.start ≤ v.stop ∧ v.stop ≤ m.size

/-- Spatial disjointness for intervals belonging to this one allocation. -/
def Disjoint (a b : View) : Prop := a.stop ≤ b.start ∨ b.stop ≤ a.start

def ExclusivePair (m : Memory) (a b : View) : Prop :=
  Valid m a ∧ Valid m b ∧ Disjoint a b

def CanWrite (m : Memory) (v : View) (i : Nat) : Prop :=
  Valid m v ∧ Contains v i

instance (v : View) (i : Nat) : Decidable (Contains v i) :=
  inferInstanceAs (Decidable (_ ∧ _))

instance (m : Memory) (v : View) : Decidable (Valid m v) :=
  inferInstanceAs (Decidable (_ ∧ _ ∧ _ ∧ _ ∧ _))

instance (a b : View) : Decidable (Disjoint a b) :=
  inferInstanceAs (Decidable (_ ∨ _))

instance (m : Memory) (a b : View) : Decidable (ExclusivePair m a b) :=
  inferInstanceAs (Decidable (_ ∧ _ ∧ _))

instance (m : Memory) (v : View) (i : Nat) : Decidable (CanWrite m v i) :=
  inferInstanceAs (Decidable (_ ∧ _))

def leftView (allocation : AllocationId) (lease : LeaseId) (cut : Nat) : View :=
  ⟨allocation, lease, 0, cut⟩

def rightView (allocation : AllocationId) (lease : LeaseId) (cut size : Nat) : View :=
  ⟨allocation, lease, cut, size⟩

theorem split_disjoint (allocation : AllocationId) (lease : LeaseId) (cut size : Nat) :
    Disjoint (leftView allocation lease cut) (rightView allocation lease cut size) := by
  exact Or.inl (Nat.le_refl cut)

theorem split_exclusive (m : Memory) (cut : Nat)
    (alive : m.status = .live) (within : cut ≤ m.size) :
    ExclusivePair m (leftView m.allocation m.lease cut)
      (rightView m.allocation m.lease cut m.size) := by
  simp [ExclusivePair, Valid, Disjoint, leftView, rightView, alive, within]

theorem disjoint_indices {a b : View} {i j : Nat}
    (apart : Disjoint a b) (left : Contains a i) (right : Contains b j) : i ≠ j := by
  simp only [Disjoint, Contains] at *
  omega

theorem overlapping_views_not_exclusive {m : Memory} {a b : View} {i : Nat}
    (left : Contains a i) (right : Contains b i) : ¬ExclusivePair m a b := by
  intro pair
  exact disjoint_indices pair.2.2 left right rfl

example : Disjoint (⟨7, 11, 0, 4⟩ : View) ⟨7, 11, 4, 8⟩ := by
  decide

example : ¬Disjoint (⟨7, 11, 0, 5⟩ : View) ⟨7, 11, 4, 8⟩ := by
  decide

theorem authorized_in_bounds {m : Memory} {v : View} {i : Nat}
    (authorized : CanWrite m v i) : i < m.size := by
  simp only [CanWrite, Valid, Contains] at authorized
  omega

/-- Pure heap update. Authorization is checked by `writeThrough`. -/
def store (m : Memory) (i value : Nat) : Memory :=
  { m with cells := fun k => if k = i then value else m.cells k }

@[simp] theorem store_at (m : Memory) (i value : Nat) :
    (store m i value).cells i = value := by
  simp [store]

@[simp] theorem store_elsewhere (m : Memory) (i value k : Nat) (different : k ≠ i) :
    (store m i value).cells k = m.cells k := by
  simp [store, different]

@[simp] theorem valid_store (m : Memory) (v : View) (i value : Nat) :
    Valid (store m i value) v ↔ Valid m v := by
  rfl

@[simp] theorem canWrite_store (m : Memory) (v : View) (i value k : Nat) :
    CanWrite (store m i value) v k ↔ CanWrite m v k := by
  rfl

theorem store_preserves_other_view {a b : View} {i : Nat}
    (apart : Disjoint a b) (left : Contains a i) (m : Memory) (value : Nat) :
    ∀ j, Contains b j → (store m i value).cells j = m.cells j := by
  intro j right
  exact store_elsewhere m i value j (Ne.symm (disjoint_indices apart left right))

/-- This model rejects a write dynamically; a proved precondition permits its
check to be erased by a future lowering theorem. No erasure is assumed here. -/
def writeThrough (v : View) (i value : Nat) : StateM Memory Bool := do
  let m ← get
  if CanWrite m v i then
    set (store m i value)
    return true
  else
    return false

def twoWrites (a b : View) (i j x y : Nat) : StateM Memory (Bool × Bool) := do
  let left ← writeThrough a i x
  let right ← writeThrough b j y
  return (left, right)

/-- `vcgen` handles the sequencing/state effects; the permission and interval
lemmas establish that both checked writes succeed without interfering. -/
theorem twoWrites_spec (a b : View) (i j x y : Nat)
    (apart : Disjoint a b) (left : Contains a i) (right : Contains b j) :
    ⦃fun m => Valid m a ∧ Valid m b⦄
      twoWrites a b i j x y
    ⦃fun result m => result = (true, true) ∧
      m.cells i = x ∧ m.cells j = y ∧ Valid m a ∧ Valid m b⦄ := by
  have different : i ≠ j := disjoint_indices apart left right
  vcgen [twoWrites, writeThrough]
  all_goals simp_all [CanWrite, Valid, store]

/-- The untouched heap cells and both identities are preserved, not merely the
two cells mentioned in the result specification. -/
theorem twoWrites_frame_spec (before : Memory) (a b : View) (i j x y : Nat)
    (left : Contains a i) (right : Contains b j) :
    ⦃fun m => m = before ∧ Valid m a ∧ Valid m b⦄
      twoWrites a b i j x y
    ⦃fun result m => result = (true, true) ∧
      m.allocation = before.allocation ∧ m.lease = before.lease ∧
      m.size = before.size ∧ m.status = before.status ∧
      (∀ k, k ≠ i → k ≠ j → m.cells k = before.cells k)⦄ := by
  vcgen [twoWrites, writeThrough]
  case vc1 =>
    rename_i pre _ _
    rcases pre with ⟨rfl, _, _⟩
    refine ⟨rfl, rfl, rfl, rfl, ?_⟩
    intro k hi hj
    simp [store, hi, hj]
  case vc2 =>
    rename_i pre _ denied
    exact False.elim (denied ⟨(valid_store m b i x).mpr pre.2.2, right⟩)
  case vc3 =>
    rename_i pre denied _
    exact False.elim (denied ⟨pre.2.1, left⟩)
  case vc4 =>
    rename_i pre denied _
    exact False.elim (denied ⟨pre.2.1, left⟩)

theorem ended_lease_write_spec (v : View) (i value : Nat) :
    ⦃fun m => m.status ≠ .live⦄
      writeThrough v i value
    ⦃fun result m => result = false ∧ m.status ≠ .live⦄ := by
  vcgen [writeThrough]
  all_goals simp_all [CanWrite, Valid]

def release (policy : ReleasePolicy) (m : Memory) : Memory :=
  { m with status := match policy with | .free => .freed | .pool => .pooled }

def AllocationLive (m : Memory) : Prop := m.status ≠ .freed

theorem released_view_invalid (policy : ReleasePolicy) (m : Memory) (v : View) :
    ¬Valid (release policy m) v := by
  cases policy <;> simp [release, Valid]

theorem released_write_forbidden (policy : ReleasePolicy) (m : Memory) (v : View) (i : Nat) :
    ¬CanWrite (release policy m) v i := by
  exact fun h => released_view_invalid policy m v h.1

theorem pooling_preserves_allocation (m : Memory) : AllocationLive (release .pool m) := by
  simp [AllocationLive, release]

theorem freeing_ends_allocation (m : Memory) : ¬AllocationLive (release .free m) := by
  simp [AllocationLive, release]

theorem pooling_preserves_cells (m : Memory) (i : Nat) :
    (release .pool m).cells i = m.cells i := rfl

/-- A result footprint lists every lease on which the result depends. An
independent/static/owned result may carry no dependency on the current lease.
`Probe.lean` extracts it from the tiny result language; extraction from arbitrary
jpp values remains outside this experiment. -/
def EscapeSafe (lease : LeaseId) (footprint : List LeaseId) : Prop := lease ∉ footprint

theorem independent_result_safe (lease : LeaseId) : EscapeSafe lease [] := by
  simp [EscapeSafe]

theorem borrowed_result_rejected (lease : LeaseId) : ¬EscapeSafe lease [lease] := by
  simp [EscapeSafe]

theorem other_lease_result_safe {current other : LeaseId} (different : current ≠ other) :
    EscapeSafe current [other] := by
  simp [EscapeSafe, different]

/-- Non-escape admits exactly footprints that cannot use the ended lease. -/
theorem safe_result_has_no_ended_lease {lease : LeaseId} {footprint : List LeaseId}
    (safe : EscapeSafe lease footprint) : ∀ dependency ∈ footprint, dependency ≠ lease := by
  intro dependency member equal
  subst dependency
  exact safe member

end BorrowModel

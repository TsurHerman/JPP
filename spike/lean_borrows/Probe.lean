import BorrowModel
import Cleanup

/-!
The tiny source language has exactly two declared mutable views, indexed
accesses, one possible early error, and unrelated scalar work. There are no
hidden calls, captures, or heap stores. Result dependencies are computed from
the result constructor, including nested pairs, rather than supplied by a
caller as an unchecked list. This is deliberately not a jpp parser.
-/
namespace Probe
open BorrowModel

inductive Side where
  | left | right
  deriving DecidableEq, Repr

inductive Op where
  | write (side : Side) (index value : Nat)
  | read (side : Side) (index : Nat)
  | failIf
  | independent
  deriving DecidableEq, Repr

def usesBorrow : Op → Bool
  | .write .. | .read .. => true
  | .failIf | .independent => false

inductive ResultShape where
  | scalar
  | borrow (side : Side)
  | pair (left right : ResultShape)
  deriving DecidableEq, Repr

def footprint : ResultShape → List LeaseId
  | .scalar => []
  | .borrow _ => [1]
  | .pair a b => footprint a ++ footprint b

structure Program where
  size : Nat
  left : View
  right : View
  body : List Op
  result : ResultShape
  deriving Repr

def initial (p : Program) : Memory :=
  { allocation := 1, lease := 1, size := p.size, cells := fun _ => 0, status := .live }

def viewOf (p : Program) : Side → View
  | .left => p.left
  | .right => p.right

def opValid (p : Program) : Op → Bool
  | .write side index value =>
      decide (CanWrite (initial p) (viewOf p side) index) && decide (value < 256)
  | .read side index => decide (CanWrite (initial p) (viewOf p side) index)
  | .failIf | .independent => true

def viewsValid (p : Program) : Bool :=
  decide (Valid (initial p) p.left) && decide (Valid (initial p) p.right) &&
    decide (p.left.stop ≤ p.right.start ∨ p.right.stop ≤ p.left.start)

def noEscape (p : Program) : Bool := !(footprint p.result).contains 1

def accepted (p : Program) : Bool :=
  viewsValid p && p.body.all (opValid p) && noEscape p

structure CheckedProgram where
  source : Program
  valid : accepted source = true

def check (p : Program) : Except String CheckedProgram :=
  if h : accepted p = true then .ok ⟨p, h⟩
  else if !viewsValid p then .error "overlapping or invalid mutable views"
  else if !(p.body.all (opValid p)) then .error "out-of-bounds access or non-byte write"
  else .error "borrow escapes its lease, including through a nested result"

theorem checked_no_escape (p : CheckedProgram) :
    EscapeSafe 1 (footprint p.source.result) := by
  have h := p.valid
  simp [accepted, noEscape, EscapeSafe] at *
  exact h.2

theorem checked_exclusive (p : CheckedProgram) :
    ExclusivePair (initial p.source) p.source.left p.source.right := by
  have h := p.valid
  simp [accepted, viewsValid, ExclusivePair, Disjoint] at *
  exact ⟨h.1.1.1.1, h.1.1.1.2, h.1.1.2⟩

theorem checked_accesses (p : CheckedProgram) :
    ∀ op ∈ p.source.body, opValid p.source op = true := by
  have h := p.valid
  simp only [accepted, Bool.and_eq_true, List.all_eq_true] at h
  exact h.1.2

def sample : Program :=
  { size := 8
    left := ⟨1, 1, 0, 4⟩
    right := ⟨1, 1, 4, 8⟩
    body := [.write .left 1 11, .failIf, .write .right 5 22,
      .read .left 1, .read .right 5, .independent]
    result := .scalar }

def overlap : Program := { sample with right := ⟨1, 1, 3, 8⟩ }
def escape : Program := { sample with result := .borrow .left }
def nestedEscape : Program := { sample with result := .pair .scalar (.borrow .right) }
def badIndex : Program := { sample with body := [.write .left 5 99] }

theorem sample_accepted : accepted sample = true := by decide
theorem overlap_rejected : accepted overlap = false := by decide
theorem escape_rejected : accepted escape = false := by decide
theorem nested_escape_rejected : accepted nestedEscape = false := by decide
theorem bad_index_rejected : accepted badIndex = false := by decide

def checkedSample : CheckedProgram := ⟨sample, sample_accepted⟩

def plan (p : CheckedProgram) : Cleanup.Plan Op :=
  Cleanup.splitAfterLastUse usesBorrow p.source.body

theorem sample_cleanup_boundary :
    (plan checkedSample).before = sample.body.take 5 ∧
    (plan checkedSample).after = [.independent] := by decide

theorem empty_body_cleanup :
    (Cleanup.splitAfterLastUse usesBorrow []).before = [] ∧
    (Cleanup.emit (Cleanup.splitAfterLastUse usesBorrow [])).length = 1 := by decide

theorem unused_body_cleanup :
    (Cleanup.splitAfterLastUse usesBorrow [.independent]).before = [] := by decide

theorem later_read_delays_cleanup :
    (Cleanup.splitAfterLastUse usesBorrow (sample.body ++ [.read .left 1])).after = [] := by
  decide

theorem checked_suffix_has_no_borrow (p : CheckedProgram) :
    (plan p).after.any usesBorrow = false :=
  Cleanup.after_has_no_uses usesBorrow p.source.body

end Probe

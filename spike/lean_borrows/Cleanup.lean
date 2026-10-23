import Std

/-!
Pure cleanup placement for a straight-line body. The operation-specific
`uses` predicate must include every use of the leased storage. This file
proves where a cleanup may be placed; it does not establish that predicate's
soundness, reject escaping results, or model the generated Zig `defer`.
-/

namespace Cleanup

structure Plan (α : Type) where
  before : List α
  after : List α
  deriving Repr

/-- Keep source order and split immediately after the final resource use.
With no uses, the resource may be released before the entire body. -/
def splitAfterLastUse (uses : α → Bool) : List α → Plan α
  | [] => ⟨[], []⟩
  | op :: rest =>
    if (op :: rest).any uses then
      let tail := splitAfterLastUse uses rest
      ⟨op :: tail.before, tail.after⟩
    else
      ⟨[], op :: rest⟩

/-- Cleanup insertion neither drops, duplicates, nor reorders source operations. -/
theorem source_preserved (uses : α → Bool) (source : List α) :
    (splitAfterLastUse uses source).before ++
      (splitAfterLastUse uses source).after = source := by
  induction source with
  | nil => rfl
  | cons op rest ih =>
    simp only [splitAfterLastUse]
    split
    · simpa using congrArg (List.cons op) ih
    · rfl

/-- The suffix following cleanup has no resource uses. -/
theorem after_has_no_uses (uses : α → Bool) (source : List α) :
    (splitAfterLastUse uses source).after.any uses = false := by
  induction source with
  | nil => rfl
  | cons op rest ih =>
    simp only [splitAfterLastUse]
    split
    · exact ih
    · simpa using ‹¬(op :: rest).any uses = true›

theorem before_empty_iff (uses : α → Bool) (source : List α) :
    (splitAfterLastUse uses source).before = [] ↔ source.any uses = false := by
  cases source with
  | nil => simp [splitAfterLastUse]
  | cons op rest =>
    simp only [splitAfterLastUse]
    split
    next hasUse =>
      constructor
      · intro impossible; cases impossible
      · intro noUse
        exact Bool.noConfusion (hasUse.symm.trans noUse)
    next noUse =>
      constructor
      · intro _; simpa using noUse
      · intro _; rfl

/-- A nonempty prefix ends at an actual use, so the safe boundary is not
delayed across an independent operation. -/
theorem before_ends_with_use (uses : α → Bool) (source : List α) :
    (splitAfterLastUse uses source).before = [] ∨
      ∃ leading op, (splitAfterLastUse uses source).before = leading ++ [op] ∧
        uses op = true := by
  induction source with
  | nil => exact Or.inl rfl
  | cons op rest ih =>
    simp only [splitAfterLastUse]
    split
    next hasUse =>
      right
      rcases ih with empty | ⟨leading, last, eq, used⟩
      · have noTailUses := (before_empty_iff uses rest).mp empty
        have used : uses op = true := by simpa [noTailUses] using hasUse
        exact ⟨[], op, by simp [empty], used⟩
      · exact ⟨op :: leading, last, by simp [eq], used⟩
    next => exact Or.inl rfl

inductive Event (α : Type) where
  | operation (op : α)
  | cleanup
  deriving Repr

def Event.isCleanup : Event α → Bool
  | .operation _ => false
  | .cleanup => true

def emit (plan : Plan α) : List (Event α) :=
  plan.before.map Event.operation ++ [.cleanup] ++ plan.after.map Event.operation

/-- Exactly one cleanup appears in the schedule, including the empty body. -/
theorem cleanup_exactly_once (plan : Plan α) :
    (emit plan).countP Event.isCleanup = 1 := by
  simp [emit, List.countP_cons, Event.isCleanup, Function.comp_def]

/-- Removing the inserted cleanup recovers the original operations. -/
theorem emitted_source_preserved (uses : α → Bool) (source : List α) :
    (emit (splitAfterLastUse uses source)).filterMap
      (fun event => match event with
        | .operation op => some op
        | .cleanup => none) = source := by
  simpa [emit, List.filterMap_map, Function.comp_def] using source_preserved uses source

end Cleanup

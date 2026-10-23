import Probe

/-!
Connect the source checker to an operational interpreter. Reads and writes
check the current memory, rather than trusting the source checker. A checked
body is proved unable to hit either memory-permission or byte-range faults,
even after arbitrary preceding writes and on its explicit early-error path.

The scalar accumulator is mathematical `Nat`; its finite-machine lowering,
and the relation of this interpreter to emitted Zig, remain separate claims.
-/

namespace Bridge
open BorrowModel Probe

structure State where
  memory : Memory
  scalar : Nat := 0
  independentSteps : Nat := 0

inductive Fault where
  | permission
  | nonByte
  | bodyFault
  deriving DecidableEq, Repr

inductive Outcome where
  | normal (state : State)
  | fault (error : Fault) (state : State)

/-- This body's operations may change cells, but cannot change the allocation,
lease, size, or liveness on which static access validation was based. -/
def Compatible (p : Program) (memory : Memory) : Prop :=
  memory.allocation = 1 ∧ memory.lease = 1 ∧
    memory.size = p.size ∧ memory.status = .live

def Good (p : Program) (state : State) : Prop :=
  Compatible p state.memory ∧ ∀ i, state.memory.cells i < 256

def SafeOutcome (p : Program) : Outcome → Prop
  | .normal state => Good p state
  | .fault error state => error = .bodyFault ∧ Good p state

def initialState (p : Program) : State := ⟨initial p, 0, 0⟩

theorem initial_good (p : Program) : Good p (initialState p) := by
  simp [Good, Compatible, initialState, initial]

theorem compatible_access (p : Program) (memory : Memory) (view : View) (index : Nat)
    (same : Compatible p memory) :
    CanWrite memory view index ↔ CanWrite (initial p) view index := by
  rcases same with ⟨allocation, lease, size, status⟩
  simp [CanWrite, Valid, initial, allocation, lease, size, status]

theorem good_store (p : Program) (state : State) (index value : Nat)
    (good : Good p state) (byte : value < 256) :
    Good p { state with memory := store state.memory index value } := by
  refine ⟨good.1, ?_⟩
  intro cell
  by_cases same : cell = index
  · simpa [store, same] using byte
  · simpa [store, same] using good.2 cell

def step (p : Program) (fail : Bool) (op : Op) (state : State) : Outcome :=
  match op with
  | .write side index value =>
      if CanWrite state.memory (viewOf p side) index then
        if value < 256 then
          .normal { state with memory := store state.memory index value }
        else .fault .nonByte state
      else .fault .permission state
  | .read side index =>
      if CanWrite state.memory (viewOf p side) index then
        .normal { state with scalar := state.scalar + state.memory.cells index }
      else .fault .permission state
  | .failIf => if fail then .fault .bodyFault state else .normal state
  | .independent => .normal { state with independentSteps := state.independentSteps + 1 }

/-- Errors stop the body immediately and retain its current memory state. -/
def execute (p : Program) (fail : Bool) : List Op → State → Outcome
  | [], state => .normal state
  | op :: rest, state =>
      match step p fail op state with
      | .normal next => execute p fail rest next
      | .fault error next => .fault error next

theorem valid_step_safe (p : Program) (fail : Bool) (op : Op) (state : State)
    (valid : opValid p op = true) (good : Good p state) :
    SafeOutcome p (step p fail op state) := by
  cases op with
  | write side index value =>
      simp only [opValid, Bool.and_eq_true, decide_eq_true_eq] at valid
      have authorized := (compatible_access p state.memory (viewOf p side) index good.1).mpr valid.1
      simpa [step, authorized, valid.2, SafeOutcome] using
        good_store p state index value good valid.2
  | read side index =>
      simp only [opValid, decide_eq_true_eq] at valid
      have authorized := (compatible_access p state.memory (viewOf p side) index good.1).mpr valid
      simpa [step, authorized, SafeOutcome, Good] using good
  | failIf =>
      cases fail <;> simp [step, SafeOutcome, good]
  | independent =>
      simpa [step, SafeOutcome, Good] using good

/-- Generic execution theorem, proved over the actual interpreter rather than
the checker's Boolean result. The induction carries changed cells forward. -/
theorem valid_execution_safe (p : Program) (fail : Bool) (body : List Op)
    (state : State) (valid : ∀ op ∈ body, opValid p op = true)
    (good : Good p state) : SafeOutcome p (execute p fail body state) := by
  induction body generalizing state with
  | nil => exact good
  | cons op rest ih =>
      have headValid := valid op (by simp)
      have restValid : ∀ next ∈ rest, opValid p next = true := by
        intro next member
        exact valid next (by simp [member])
      have headSafe := valid_step_safe p fail op state headValid good
      simp only [execute]
      cases result : step p fail op state with
      | normal next =>
          apply ih next restValid
          simpa [result, SafeOutcome] using headSafe
      | fault error next =>
          simpa [result] using headSafe

/-- Every accepted source body avoids permission and byte-range faults on both
settings of its runtime error flag. Explicit body errors remain ordinary exits. -/
theorem checked_execution_safe (p : CheckedProgram) (fail : Bool) :
    SafeOutcome p.source
      (execute p.source fail p.source.body (initialState p.source)) := by
  exact valid_execution_safe p.source fail p.source.body (initialState p.source)
    (checked_accesses p) (initial_good p.source)

/-- Static validation implies native index bounds at any reached memory with
the preserved metadata; it is not merely the original Boolean check again. -/
theorem checked_write_in_bounds (p : CheckedProgram) (side : Side) (index value : Nat)
    (present : Op.write side index value ∈ p.source.body)
    (memory : Memory) (same : Compatible p.source memory) :
    CanWrite memory (viewOf p.source side) index ∧ index < memory.size := by
  have valid := checked_accesses p (.write side index value) present
  simp only [opValid, Bool.and_eq_true, decide_eq_true_eq] at valid
  have authorized := (compatible_access p.source memory (viewOf p.source side) index same).mpr valid.1
  exact ⟨authorized, authorized_in_bounds authorized⟩

theorem checked_read_in_bounds (p : CheckedProgram) (side : Side) (index : Nat)
    (present : Op.read side index ∈ p.source.body)
    (memory : Memory) (same : Compatible p.source memory) :
    CanWrite memory (viewOf p.source side) index ∧ index < memory.size := by
  have valid := checked_accesses p (.read side index) present
  simp only [opValid, decide_eq_true_eq] at valid
  have authorized := (compatible_access p.source memory (viewOf p.source side) index same).mpr valid
  exact ⟨authorized, authorized_in_bounds authorized⟩

end Bridge

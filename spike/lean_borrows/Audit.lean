import Lean
import BorrowModel
import Cleanup
import Probe
import Scope
import Bridge

/-! Audit the transitive axiom dependencies of every theorem in this probe.
Lean's three standard logical axioms are allowed. Admitted proofs, custom
axioms, and native-evaluation axioms fail this build. -/
open Lean Elab Command

run_cmd do
  let env ← getEnv
  let namespaces := [`BorrowModel, `Cleanup, `Probe, `BorrowScope, `Bridge]
  let allowed := [`propext, `Classical.choice, `Quot.sound]
  let mut checked : Nat := 0
  for (name, info) in env.constants.toList do
    if namespaces.any (·.isPrefixOf name) then
      match info with
      | .thmInfo _ =>
        for axiomName in ← collectAxioms name do
          unless allowed.contains axiomName do
            throwError "{name} depends on forbidden axiom {axiomName}"
        checked := checked + 1
      | .axiomInfo _ => throwError "custom probe axiom: {name}"
      | _ => pure ()
  unless checked > 0 do throwError "no probe theorems found"
  logInfo m!"Lean probe: {checked} theorem axiom closures checked"

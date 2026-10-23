# Proof-directed resource scopes

Status: VALIDATED isolated Lean/native probe, 2026-10-23. Run
`sh spike/lean_borrows/run.sh` with Lean 4.35.0 and Zig 0.16. The normal jpp
build still needs only Zig. Integration into the language, ownership rules,
contract syntax, and proof staging remain OPEN.

The [probe and its exact claims](../spike/lean_borrows/README.md) explore a
sidecar that validates disjoint mutable views, rejects escaping borrowed
results, and inserts cleanup. A general Lean transformation splits a finite
operation list after its final lease use. Its output controls the scope of a
generated Zig `defer`. Caller context selects the actual release method through
the active dispatcher, including returning the allocation to a pool.

The useful distinction is between an allocation and a lease. Freeing ends
both; pooling ends the lease while retaining the allocation. A borrowed view
cannot survive either end of its lease. A release contract therefore need not
require physical deallocation, but it must consume the current lease exactly
once and preserve the promised result/error behavior.

Lean's `vcgen` checks the modeled write and resource-scope programs, including
cleanup after a returned error. A separate execution proof connects the toy
source checker to sequential memory operations. A general `VerifiedRelease`
contract permits alternative modeled cleanup implementations. Native tests
exercise actual jpp caller overrides, exact ordering, failed acquisition,
returned body errors, and the pool owner's retained data.

Cleanup is inserted at the earliest boundary after the final resource use in
this straight-line model, before later unrelated operations. That is an explicit
experimental lifetime policy. Cleanup may itself be observable, so this is not
a theorem that an existing lexical cleanup can always be moved earlier.

The probe does not infer aliases hidden in arbitrary source, prove the native
printer, or attach proof contracts to real jpp methods. Its effectful model,
placement proof, checked source language, and tested native adapter remain
distinct evidence. Replacing the adapter requires preserving their connection.
The authored pairwise `<:` order is unchanged and supplies no logical implication.

An eventual compiler pass could be implemented in Lean, Zig, or jpp. Its
implementation language is separate from the evidence needed to accept its
output. A Lean-backed route would define resource semantics and primitive
contracts, generate obligations for selected implementations and their caller
contexts, and check evidence before accepting the cleanup plan. Bounded
automation would report unresolved obligations instead of accepting them.

Before integration, decide how contracts remain stable across caller overrides,
how ownership/capture footprints are inferred, which native facts require Zig
elaboration, how errors and branches change placement, and how checked models
are connected to emitted operations. Arbitrary Zig grounds remain an explicit
trust boundary until their behavior is modeled or validated.

# Lean borrows and cleanup insertion

Status: isolated probe. This directory does not change jpp's source language,
resolver, ownership model, or default build dependencies. Lean 4.35.0 is an
optional dependency for this experiment; Zig 0.16 remains the compiler.

Run from the repository root:

```sh
sh spike/lean_borrows/run.sh
```

With an unpacked Lean distribution instead of an `elan` installation:

```sh
LEAN_BIN=/path/to/lean-4.35.0/bin/lean sh spike/lean_borrows/run.sh
```

`lean-toolchain` pins the version for `elan`. No external Lean packages or
Mathlib are needed. The script checks theorems and their axiom dependencies,
rejects four unsafe source examples, emits `.build/generated.zig`, and runs
that generated code against the active jpp dispatcher. Outputs and caches stay
in the ignored `.build/` directory. `ZIG_BIN` can select the Zig executable.

## The experiment

One eight-byte buffer supplies two mutable views, `[0,4)` and `[4,8)`.
The toy source writes 11 through the left view, may return an error, writes 22
through the right view, reads both into an independent scalar, then performs
unrelated scalar work. The source contains no cleanup operation.

The sidecar computes the final borrow use and generates this shape:

```zig
var result: usize = 0;
{
    const lease = try native.acquire(state, fail_acquire);
    defer jpp.call(ctx, "release", .{lease});
    // Checked writes, optional error return, and scalar-producing reads.
}
// The lease has ended, including when release returned its buffer to a pool.
result += native.independent(state);
return result;
```

Cleanup registration follows successful acquisition. The inserted block ends
after the final borrow use. Zig `defer` executes cleanup on both the ordinary
block exit and a returned error inside the block. No cleanup is registered
when acquisition fails. The release call retains its caller context.

The probe deliberately chooses **last-use release**. This makes cleanup occur
before trailing unrelated work; it is an observable lifetime policy, not a
claim that moving arbitrary cleanup earlier preserves lexical-scope semantics.
The pass preserves the order of all original operations.

## Checked claims

| File | Evidence |
|---|---|
| `BorrowModel.lean` | General interval disjointness and authorized bounds; `vcgen` proves both writes succeed, chosen cells change, and other cells/metadata remain unchanged. Ended leases reject writes under free and pool policies. |
| `Cleanup.lean` | For any finite operation list and use predicate: source order is preserved; the suffix has no uses; the prefix ends at its last use; the schedule contains exactly one cleanup. |
| `Probe.lean` | Two-view source validation, result dependencies computed through nested result constructors, no escaping current-lease result, and empty/unused/later-use placement examples. |
| `Bridge.lean` | Every accepted body executes without a permission or byte-value fault, including after prior writes and on the explicit body-error path; actual accesses are in bounds. |
| `Scope.lean` | `vcgen` proves cleanup once on normal and error returns, preserving the body's scalar/error and completed write. A caller-selected action must meet `VerifiedRelease`; both modeled free and pool actions do. |
| `Emit.lean` | Executable Lean sidecar uses the validated source and proved split to print the native sample. |
| `Native.zig` | Nine executions through real allocations and jpp dispatch: default freeing, caller pooling, reversed caller order, each with success, body failure, and acquisition failure. |
| `Audit.lean` | Every probe theorem's transitive axiom closure permits only Lean's standard `propext`, `Classical.choice`, and `Quot.sound`. No admitted proofs, custom axioms, or native-evaluation axioms. |

The native checks require result 40 (11 + 22 + 7), exact effect order, one
acquisition, exactly one release after success or body failure, and zero
releases after acquisition failure. Pooling keeps the buffer and its written
contents for the pool owner, while ending the user's lease. The test's pool
owner subsequently frees that allocation.

Rejections exercise overlapping views, an out-of-view write, a returned view,
and a view hidden inside a paired result. Adding another read after unrelated
work moves the proved boundary later. With no uses it can move before the body.

## What remains outside the proof

This is a small explicitly modeled language, not a borrow checker for arbitrary
jpp or Zig. It has one allocation and one lease, two views, finite straight-line
operations, an explicit possible error, and structural result dependencies.
It has no unknown calls, heap-stored aliases, closures, loops, general branches,
reborrowing, pool reacquisition, concurrency, ownership transfer, or panic and
cancellation semantics. Independent scalar results are exercised; constructing
and returning an independently allocated copy is separate work.

The generic proofs concern the Lean model. The Zig printer and native primitive
implementations are a tested trust boundary: there is no refinement theorem
connecting Lean's mathematical memory to native pointers or proving Zig's
`defer`. Native generation intentionally supports the checked eight-byte scalar
fixture only, bounding representation conversions and accumulator arithmetic.
The model's dynamic permission checks are not themselves native code generation.

The real dispatcher selects the native free/pool overrides in the execution
tests. It does not yet require a Lean certificate from arbitrary jpp methods.
`VerifiedRelease` demonstrates that contract in the model only. The two model
policies keep memory contents for reasoning; physical deallocation is represented
by invalidating access, not by assigning meaningful contents to freed memory.

`vcgen` verifies effectful program contracts; the small last-use algorithm
constructs the schedule and ordinary Lean induction proves its placement laws.
Lean does not infer the desired ownership rules or invent a cleanup policy.

Primary references: [Lean 4.35 vcgen](https://lean-lang.org/doc/reference/4.35.0/The--vcgen--tactic/)
and [the Lean 4.35 release](https://lean-lang.org/doc/reference/4.35.0/releases/v4.35.0/).

# Runtime matrix-vector multiplication across scoped views

The source formula contracts each logical row with a vector and fills an output
whose length is known only at runtime. `withMatvec(A, x) do y { ... }` keeps that
output valid for its consumer and releases it on exit. `matvecInto(out, A, x)`
supports reusing an existing live output. General ownership transfer remains
unbuilt: an output view cannot be returned from its resource scope.

Native fixture leaves implement allocation, release, checked affine-view
metadata, indexing, and iteration through explicitly supplied callbacks. The
multiply/add contraction, row policy, shape decision, and scoped composition
are jpp source. Views preserve their originating scope region; source cannot
project their raw backing fields. This case does not select a public array ABI.

Tests cover padded rows, strided vector elements, a nonzero base offset,
transposition by stride permutation, multiple runtime shapes, zero rows and
columns, and reuse of one output. A shape mismatch occurs before allocation.
Assertions name error outcomes directly; rejected computations have consumers
that fail unconditionally if invoked, so an empty placeholder cannot hide a call.
Invalid or overflowing view bounds and overlapping output/input spans are
rejected before writes. Overlap checks conservatively compare occupied address
envelopes; they do not prove arbitrary strided index sets disjoint. Zero-stride
inputs broadcast, but zero-stride outputs with multiple coordinates are rejected.
Empty rows ignore unused row strides. Scalar indexing asserts valid metadata
and logical index bounds before computing an address; invalid indexing is a
fixture contract violation rather than a recoverable error.

Allocation failure is deterministically injected before the underlying native
allocation and runs no row or cleanup; it does not simulate OS exhaustion.
A source row failure after one completed row releases the partial output exactly
once. Another program checks
a callback whose return type is only a finite error set. A pool program
overrides acquisition/release with a pool: the same algebra runs, both scopes
end, and the second lease reuses the allocation for changed input values. The
pool owner finally frees its retained allocation. All programs use a native DebugAllocator and check
that deinitialization reports no leaked input or output allocations.
Native fixture setup asserts dimensions, padding, and offset in 0..1024 and
input stride in 1..1024; it is not a general checked external-input parser.

Only nonnegative strides and f64 arithmetic are exercised. General alias
analysis, arbitrary native pointer escapes, mutable-borrow exclusivity,
ownership transfer, asynchronous cleanup, and panic unwinding are not claimed.

```sh
zig run src/jppc.zig -- tests/runtime_matvec tests/.gen/runtime_matvec
zig run tests/.gen/runtime_matvec/run.zig
```

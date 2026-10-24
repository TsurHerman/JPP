# Owned matrix-vector multiplication

The short `main.jpp` constructs a matrix and vector and evaluates `y = A * x`.
There are no resource callbacks around the numerical expression. `arrays.jpp`
implements tagged view records, literal constructors, runtime generators,
transpose and row views, contraction and output traversal in ordinary source.
The arithmetic expression is `total + at(a, index) * at(x, index)`.
The `caller_policy.jpp` program instruments scalar multiplication while retaining
its mathematical result. The product remains `(14, 32)`, and the counter records
exactly six scalar products. This verifies caller context reaches every term of
the source contraction without teaching a misleading meaning for `*`.

Each view contains an opaque managed backing handle. Source records, returned
aliases and closure captures retain that allocation automatically; local owners
release when their source method returns. Views share mutable storage: this is
reference semantics, without copy-on-write or exclusive borrowing. A native
finalizer stored when the backing is created frees its allocation on the last
release. The allocation-time allocator outlives all handles in this fixture.

`storage.jpp` contains allocation/finalization, raw access, scalar size/index
checks and the tag predicate. It contains no matrix traversal, contraction or
view transformation. Its native allocation result explicitly transfers ownership;
ordinary native return values use the default borrowed-result convention.

The separate validation program checks runtime rectangular and empty shapes,
returned products and transposes, closures and records retaining shared views,
observable shared mutation, output reuse, overlap rejection, shape checks before
allocation, finite allocation errors and exact destruction counts. The native
DebugAllocator is deinitialized only after the source exercise returns and drops
its locals; leaked payloads or managed control blocks fail that check. Allocation
failure is deliberately injected before native allocation, not OS exhaustion.

This is a bounded f64 library experiment, not a settled collection ABI. Runtime
iteration uses explicitly typed source recursion; constant stack usage is not
promised. Generator callbacks return f64. Public indexing requires valid logical
indices and panics on violated bounds/overflow contracts; shape/allocation errors
are finite native errors explicitly forwarded by source methods. Output alias
checks conservatively reject a shared backing allocation. `matvecInto` consumes
already constructed views; the allocating `matvec` and `*` interfaces also
forward constructor errors explicitly. General mutable alias
proofs, cycle collection, threads and ownership of arbitrary native pointers remain
outside this case. The older `runtime_matvec` case continues to exercise explicit
scoped leases for resources that need that different lifetime boundary.

```sh
zig run src/jppc.zig -- tests/owned_matvec tests/.gen/owned_matvec
zig run tests/.gen/owned_matvec/run.zig
```

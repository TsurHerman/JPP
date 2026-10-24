# Runtime-sized inner products expose Boolean dispatch

The application accepts two vectors whose lengths arrive at runtime. It computes
the Hermitian inner product when the lengths agree and returns `ShapeMismatch`
otherwise. The same native slice type handles all dimensions: shape is not a
compile-time type parameter here.

`algebra.jpp` keeps the two-argument entry and the three-argument true/false
methods under the same `inner` word; arity distinguishes their roles. It contains
the comparison, arithmetic and
reduction callback. This source was previously blocked by missing Boolean value
patterns and runtime Boolean table injection. `storage.jpp` supplies only native
slice facts and a checked callback traversal. `input.jpp` allocates test data at
runtime and keeps its owner alive until the consumer returns; it does not define
a public ownership API.

The executable checks complex phase, conjugate symmetry, norm, empty and
one-element reductions, a length of 257, mismatched lengths and explicit source
error handling. The result type is `error{ShapeMismatch}!Complex64`. A caller's
term implementation counts execution: failures and empty inputs never evaluate
terms, accepted coordinates execute once, and reflection/type queries execute
none. An explicit true argument with unequal inputs still fails the traversal's
defensive check: Boolean dispatch does not prove a relation between lengths.

Reflection reports unresolved runtime Boolean branch analysis as incomplete;
return-type inference separately checks the callable body. Native allocation,
borrowing, and memory release remain fixture responsibilities. The experiment
develops finite dispatch; it does not claim complete tensors or memory safety.

Run:

```sh
zig run src/jppc.zig -- tests/runtime_inner tests/.gen/runtime_inner
zig run tests/.gen/runtime_inner/run.zig
```

See [the workload-driven plan](../../design/workload_driven_algebra.md).

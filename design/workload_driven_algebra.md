# Developing the language through numerical workloads

Status: RUNS, 2026-10-24. Runtime matvec first drove scoped resources, then
automatic shared ownership for ordinary `y = A * x`. The owned example keeps
constructors, views, traversal and multiplication in jpp. General source type
construction, general iteration syntax, exclusive ownership and fusion remain OPEN.
`Base.Memory` now adds reusable typed element storage, shared contiguous views
and partial-construction rollback. The array workload's shape layer remains a
fixture while a general array interface is developed.
Its lifecycle, error classification and range policy now use source dispatch
over small backend leaves. Generic bounded folds and captured source finalizers
support that implementation. Validation runs `zig build test demo probes -j4 --summary all`,
including every language case and the demo.

The destination is useful tensor computation and quantum simulation. It is a
source of requirements, not a requirement to finish a simulator before improving
the language. Each increment should attempt ordinary application code, expose a
specific missing capability, and implement and test that capability generally.

## The experiment and its criticism

The first experiment composes complex arithmetic, inner products, matrix
multiplication and Kronecker products into a two-qubit calculation. Its independent
checks cover rectangular matrices, complex phase, basis order, Bell correlations
and CHSH. See [the algebra case](../tests/linear_algebra/test.md) and
[the quantum case](../tests/quantum/test.md).

`Base.Complex` defines `Complex64`, with two float64 components, and source
arithmetic. `Base.FixedArray` now builds immutable source records and tuples;
`Base.Collection` authors generic traversal through storage-provider words.
`Base.LinearAlgebra` expresses the mathematical algorithms in ordinary jpp bodies
using callbacks. Tuple shape is part of the type; its entries are runtime data.
This is useful test infrastructure and an initial library, but a program loaded
from input will not necessarily know R or C during compilation.

The criticism is therefore substantive: constraining every example to fixed
arrays avoids the very requirements that should drive development. It also
cannot choose the future allocation, borrowing, tensor representation or fusion
model. A dense gate matrix is a small reference implementation, not a scalable
state-vector simulation strategy.

## The first exposed language gap

The next experiment accepts two borrowed vectors with runtime lengths and
computes their Hermitian inner product. Its result is a scalar, so this experiment
can exercise real runtime dimensions without first deciding who owns a returned
buffer. The desired source is:

```jpp
inner(a, b) = inner(length(a) == length(b), a, b)

inner(true, a, b) = foldPairs(zero(elementType(a)), a, b) do total, x, y {
    total + conjugate(x) * y
}
inner(false, a<:Any, b<:Any) = ShapeMismatch
```

These are three methods of one word. The two-argument method computes the
condition and calls the three-argument form; arity separates the entry method
from the Boolean methods, so no separate helper name is needed.

Before this increment, even named constants bound to true/false were rejected
as signature patterns: `static patterns currently require type, enum or error
values`. A native enum adapter or a native conditional taking explicit callbacks
could work around that limitation. Neither demonstrates that the source can use
the Boolean result of an ordinary comparison as a dispatch fact.

The selected language increment is **exact Boolean patterns and demand-driven
Boolean dispatch**. It extends the existing finite-case mechanism, using the
execution resolver for specificity, context selection, branch typing and calls.
It does not introduce a separate conditional matcher.

The broader suite exposed repeated demand analysis during return inference,
metadata tracking and execution. A cache keyed by both resolution/execution
contexts, word and argument-pack type removes those repeated walks. Compiler
evaluation quotas were not increased. The Base facade also imports its foundation
explicitly, so adding numerical siblings does not silently import their operators
and dependencies into existing programs.

- `true` and `false`, or declared Boolean constants, can be exact patterns.
- A direct runtime Boolean is split when applicability or type-valued
  continuation requires its case. Generic forwarding keeps it runtime.
- Both runtime cases must resolve. A known static Boolean needs only its case.
- The chosen Boolean becomes a static branch fact. It establishes no symbolic
  relationship between the other inputs: true does not prove two lengths equal.
- Ordinary arguments remain eager and execute once in source order. Only the
  selected method body runs. `&&` and `||` remain ordinary eager words.
- Branch results use the existing return-join rules. A successful Complex64
  and ShapeMismatch can join to a native error union; handling it is explicit.
- Literal arguments retain the existing staging policy: incidental source
  literals are data, while declared constants and explicit static fields retain
  their values. This increment does not silently make every Boolean literal a
  compile-time input.
- Runtime integer guards, intervals and general correlated conditions remain
  unimplemented. An ordinary runtime comparison followed by Boolean dispatch
  does not implement a dependent type proof or a constraint solver.

[Runtime inner products](../tests/runtime_inner/test.md) exercises lengths
0, 1, 2, 3 and 257 through the same slice type. Shape errors skip the reduction;
the checked native traversal also refuses unequal lengths independently of the
source comparison. Inputs stay alive in their native owner throughout the call.
The example returns algebraic zero for empty inputs; it does not call an empty
vector a normalized quantum state.

## The next exposed gap: runtime output, shared views, and cleanup

Matrix-vector multiplication maps an R-by-C matrix and a C-vector to an R-vector.
The result length depends on runtime input. Fixed arrays cannot represent that
requirement without specializing the whole program on each shape. Returning a
native slice is also insufficient: it describes storage but does not state who
keeps that storage alive or releases it.

The workload has two entry points: `matvecInto(out, A, x)`
writes into existing storage, and `withMatvec(A, x) do out { ... }` allocates a
temporary output that the callback consumes. Source callbacks express the row
contraction. Native leaves provide allocation, checked indexing and traversal.
Allocation and release remain ordinary context-selected policies.

A matrix view maps coordinates to backing indices:

```
index(i, j) = offset + i * rowStride + j * columnStride
```

A row fixes i. A transpose exchanges the axes and their strides. Neither operation
allocates another matrix. A vector similarly has an offset, length and stride.
The adapter checks arithmetic overflow and backing bounds, handles empty axes
without subtracting from zero, and conservatively refuses output/input span
overlap before writing. This is an explicit fixture policy, not a general proof
of disjoint mutable borrows.

The criticism of an allocation-only primitive is that cleanup can leave a
returned row, record or closure pointing at freed storage. The criticism of a
blanket pointer ban is that it also rejects valid outer-scope views and unrelated
storage. The refined language step is a **region-specific result boundary**:

- `Base.Scope.withResource` acquires inside a captured callback, supplies an
  authenticated scoped borrow, and releases once after normal or error return.
  Failed acquisition runs neither the consumer nor cleanup.
- Results cannot structurally retain the closing region, including through
  nested records, error payloads, pointers or closure captures. Outer-region and
  independent results can pass through.
- Source cannot project or splat the borrow's raw backing fields. Native view
  adapters derive views with `jpp.reborrow`, preserving the region.
- Allocation, computation and release use their explicit callbacks' captured
  dispatch contexts. The native primitive fixes scheduling, not allocation or
  pooling policy.

This is a real restriction in the active language and a useful scoped allocation
API. It is deliberately smaller than a general ownership system. Native adapters
are trusted not to erase or store aliases beyond their lease. Region identities
belong to scope specializations rather than unique runtime invocations, which
can conservatively reject some valid nesting. The full contract is in
[resource scopes](resource_scopes.md).

An ordinary allocating `matvec(A, x)` that returns an owner needed a rule for
consumption, copying, transfer and failure rollback. Simply copying a shallow
owner struct or suppressing cleanup would leave double-release and use-after-free
possible. That was the next ownership question exposed by the workload; scoped
outputs do not answer it by renaming a slice as an owner.

The larger storage adapter also exposed a compiler scalability limit: repeated
lexical declaration scans for fresh signature inputs exhausted Zig's default
evaluation budget in an ordinary module. Declaration lookup now caches both
hits and misses by lexical scope and name, preserving import order and identity.
This does not change dispatch or raise compiler evaluation quotas.

## Ordinary values expose the memory-model gap

The scoped experiment still required a consumer callback around each output and
kept traversal and view construction in native code. The useful target is:

```jpp
A = matrix((1.0, 2.0, 3.0), (4.0, 5.0, 6.0))
x = vector(1.0, 2.0, 3.0)
y = A * x
```

[Owned matvec](../tests/owned_matvec/test.md) now executes that source. A matrix
or vector is an ordinary record with shape/stride metadata and an opaque managed
backing handle. The array algorithms, including runtime folds, are source
methods. Native code supplies allocation, checked scalar/index operations and
memory access. Literal construction uses shrinking packs; runtime traversal uses
explicitly annotated recursion, with no constant-stack or performance claim.

The memory model is automatic shared ownership. Stored records, projections and
closure captures retain their managed contents. Returning a value retains it
before the function's local owners release. Copies share the allocation and
its mutation; the last reference invokes the finalizer fixed at creation.
Native grounds distinguish borrowed returns from explicitly transferred owned
results. The [ownership contract](managed_values.md) applies beyond arrays.

This choice makes returned transposes, row records and closures safe without
requiring a borrow proof before ordinary numerical code can be written. It costs
reference-count traffic and may retain recursive locals until the call unwinds.
It does not collect cycles or make shared mutation exclusive. Scoped leases stay
separate: putting a scoped borrow in a managed container does not permit escape.
Those limits are explicit next experiments, not properties hidden by the fixture.

The next storage increment is [Base.Memory](memory.md): a generic initialized
buffer owns its elements as well as its bytes. Constructor callbacks may fail;
only the completed prefix is released, in reverse order, and no partial buffer
is published. Replacement retains the new element before dropping the old one.
Shared views and owned reads survive the creating function. The library keeps
each allocation's allocator, while counters and injected failure policies remain
in tests. Its lifecycle is now source code using a generic bounded fold and a
captured source finalizer. Native leaves supply representation facts and memory
operations. Matrix traversal remains a separate source algorithm.

Shape mismatch is checked before result allocation. Allocation errors are finite
values handled by ordinary methods, including an explicit two-error multiplication
case. There is no implicit propagation in dispatch. Output reuse conservatively
rejects shared input backing; checked access still verifies logical and backing
bounds. Independent expected results, finalizer counts and allocator leak checks
test both the mathematics and the lifetime rule.

## Numerical and execution conventions

Postfix indexing RUNS as dispatch: `a[i, j]` calls the ordinary word
`[](a, i, j)`. It follows ordinary caller context and evaluation order, and adds
no privileged array operation to the runtime. FixedArray and Memory implement
single-index `[]` for their own storage; a caller can replace the convention
(`indexing_context`). Prefix bracket construction such as `[x, y]` or `[]`, its
type policy, multi-index conventions in Base, and indexed assignment remain OPEN.

The fixed-array experiment uses zero-based, row-major indexing. Matrices act on
column vectors. `contract(a,b)` is bilinear; `inner(a,b)` conjugates its first
operand. `adjoint` conjugates and transposes. The left tensor factor is the more
significant subsystem, so two-qubit entries are ordered 00, 01, 10, 11. Explicit
single-bit and all-four-CNOT tests establish that convention independently of
the symmetric Bell state.

Reductions are left folds in increasing index order. There is no implicit
promotion or reassociation. The initial scalar domain is float64 and Complex64;
the latter means **float64 components**, not a total 64-bit complex value.
The fixed-storage traversals and runtime folds apply explicit callbacks, so
scalar policy remains in jpp's captured caller context. Mathematical identities
are tested in the standard
arithmetic context, not promised for arbitrary user replacements of operators.

The Hermitian conventions agree with [Julia LinearAlgebra](https://docs.julialang.org/en/v1/stdlib/LinearAlgebra/).
The [IBM bit-ordering guide](https://quantum.cloud.ibm.com/docs/en/guides/bit-ordering)
and [CHSH tutorial](https://quantum.cloud.ibm.com/docs/en/tutorials/chsh-inequality)
give independent references for the quantum acceptance calculation. Those tools
are not dependencies of this implementation.

## Requirements still exposed by the destination

| Requirement | Current evidence | Next experiment |
|---|---|---|
| Runtime decisions about shapes | Boolean method selection and explicit error results | Multiple dimension checks and structured diagnostics |
| Runtime-sized input traversal | Generic bounded early-stop fold with owned state; source Memory lifecycle | Apply it to array traversal and reductions |
| Runtime-sized output storage | Base.Memory typed buffers, initialized-prefix rollback and captured allocation policy | General collection API and array construction |
| Postfix indexing | `a[i...]` lowers to ordinary `[]` dispatch; caller-selected conventions RUN | Use it inside the array/view algorithms and decide a multi-index convention |
| Ownership and views | Shared managed backing, source view records and scoped lease rejection | Cycles, lifetime optimization, unique owners and exclusive writes |
| Source type construction | Complex representation/constructor still use native grounds | Nominal record/type construction without hiding conversion policy |
| Efficient tensor execution | Eager fixed-array operations are a reference | Measure intermediate storage, then derive a fusion/materialization interface |
| Useful quantum scaling | Two-qubit dense reference with phase-sensitive tests | Apply a local gate to amplitude pairs selected by a runtime target |

The storage experiment now returns owned arrays and views while rejecting scoped
borrows that depend on a closing lease. The older resource-scope and Lean probes
are evidence to consult, not proofs of this reference-count implementation or of
a complete exclusive-ownership system.

# Developing the language through numerical workloads

Status: RUNS, 2026-10-24. `zig build test demo probes -j4 --summary all` passed
506/506 build steps and 87/87 machinery/probe tests, including all language cases.
Runtime output storage, ownership, source type construction and fusion remain OPEN.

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
arithmetic. `Base.FixedArray` adapts native Zig arrays. `Base.LinearAlgebra`
expresses the mathematical algorithms in ordinary jpp bodies using callbacks.
The shape of a native `[R][C]T` is part of its type; its entries are runtime data.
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

## Numerical and execution conventions

The fixed-array experiment uses zero-based, row-major indexing. Matrices act on
column vectors. `contract(a,b)` is bilinear; `inner(a,b)` conjugates its first
operand. `adjoint` conjugates and transposes. The left tensor factor is the more
significant subsystem, so two-qubit entries are ordered 00, 01, 10, 11. Explicit
single-bit and all-four-CNOT tests establish that convention independently of
the symmetric Bell state.

Reductions are left folds in increasing index order. There is no implicit
promotion or reassociation. The initial scalar domain is float64 and Complex64;
the latter means **float64 components**, not a total 64-bit complex value.
Native iteration applies explicit callbacks, so scalar policy remains in jpp's
captured caller context. Mathematical identities are tested in the standard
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
| Runtime-sized input traversal | Borrowed native slices and callback traversal | A source iteration protocol, including empty collections and early exit |
| Runtime-sized output storage | Native fixture owns inputs; scalar result needs no buffer | Runtime matrix-vector output with allocation failure, reuse and escape cases |
| Ownership and views | Native lifetimes only; no language escape proof | Compare scoped buffers and owned return values against the same workload |
| Source type construction | Complex representation/constructor still use native grounds | Nominal record/type construction without hiding conversion policy |
| Efficient tensor execution | Eager fixed-array operations are a reference | Measure intermediate storage, then derive a fusion/materialization interface |
| Useful quantum scaling | Two-qubit dense reference with phase-sensitive tests | Apply a local gate to amplitude pairs selected by a runtime target |

The next storage experiment should force decisions about buffer ownership rather
than invent them from the fixed-array adapter. It should include a returned
result, a temporary view, an attempted escaping view, allocation failure and
caller-selected reuse. The existing resource-scope/Lean probes are evidence to
consult, not an already implemented jpp ownership system.

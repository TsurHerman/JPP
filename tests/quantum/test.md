# Complex amplitudes, interference, and Bell correlations

This experiment uses quantum computation as a beacon for language development;
it is not a claim that general quantum or tensor programming is complete.
The deterministic state-vector example builds quantum gates from reusable
fixed-array, complex-number, and linear-algebra libraries. The quantum module
contains ordinary jpp formulas and matrices. Its only native numeric primitive
is a square root constant; it has no native quantum simulation kernel.

Matrices act on column vectors. Indices start at zero and matrix storage is
row-major. In a tensor product the left factor is the more significant bit, so
two-qubit amplitudes have basis order `|00>, |01>, |10>, |11>`. `cnot()` controls
the left bit and flips the right bit. Individual wire operations and all four
CNOT basis transitions test this convention; a symmetric Bell state alone would
not detect reversed wires.

The case checks Hadamard and phase-gate unitarity, positive and negative phase
interference, and imaginary components after an H-S-H sequence. It passes a
runtime amplitude through matrix multiplication and a capturing `do` block,
and checks that its producer executes once. Approximate checks compare both
real and imaginary components with absolute tolerance `1e-12`; NaN fails.

Bell preparation produces `(|00> + |11>)/sqrt(2)`, unit norm, and probabilities
`(0.5, 0, 0, 0.5)`. Observable expectations are computed as
`inner(state, matvec(observable, state))`, conjugating the left state. The Bell
state has unit X and Z correlations and zero local Z expectation. Choosing
`A0 = Z`, `A1 = X`, `B0 = (Z+X)/sqrt(2)`, and `B1 = (Z-X)/sqrt(2)` gives the
CHSH combination `E00 + E01 + E10 - E11 = 2*sqrt(2)`, above the classical bound
of 2. This is an ideal algebraic calculation, not a sampled physical experiment.

The example does not define stochastic measurement, noise, a circuit compiler,
runtime-sized tensor storage, ownership, or general numeric promotion.

Run from the repository root:

```sh
zig run src/jppc.zig -- tests/quantum tests/.gen/quantum
zig run tests/.gen/quantum/run.zig
```

Conventions and background: [Julia inner products and adjoints](https://docs.julialang.org/en/v1/stdlib/LinearAlgebra/),
[NumPy Kronecker indexing](https://numpy.org/doc/stable/reference/generated/numpy.kron.html),
and [IBM's Bell/CHSH tutorial](https://quantum.cloud.ibm.com/docs/en/tutorials/chsh-inequality).

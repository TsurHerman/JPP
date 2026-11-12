# Fixed-shape linear algebra authored in jpp

The source library computes a rectangular 2-by-3 times 3-by-2 product and
matrix-vector application through source fixed-size storage and generic traversal.
FixedArray constructors and Collection traversal are jpp; complex arithmetic,
contraction, Hermitian inner product, matrix application, tensor and Kronecker
products, adjoints, scaling, addition and subtraction are ordinary jpp bodies.

Independent expected scalar results distinguish bilinear contraction from the
left-conjugating Hermitian product: the selected complex vectors produce
`3 + 14i` and `-1 + 6i` respectively. Adjoint checks cover transposition and
conjugation. Tensor and rectangular Kronecker examples pin left-major,
row-major component order. Scalars retain f64 or the native Complex64 identity;
there is no mixed-type promotion or allocation in this library increment.

`linear_algebra_shape` rejects incompatible contraction lengths;
`linear_algebra_scalar` rejects an implicit real-to-complex multiplication.
This case does not implement general tensor syntax, views, mutable arrays,
allocation, ownership, lazy fusion, or quantum measurement.

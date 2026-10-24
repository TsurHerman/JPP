# Explicit bounded-stack folding

`Base.Iteration.tryFoldRange(f, count, initial)` calls `f(state, index)` for
increasing zero-based indices. The native loop keeps constant traversal stack
space; callback recursion remains the callback's responsibility. The result owns
its `state` and separately reports `status`, a finite error union of void.

An exact state-typed callback result is data. Otherwise a finite `E!State`
callback stops at the first error and returns the previous successful state,
allowing source cleanup to inspect its initialized prefix. There is no implicit
error propagation through ordinary calls. Count must be nonnegative; the native
boundary checks that contract. Empty ranges still check callback typing but do
not invoke it.

The tests cover 10,000 runtime steps, sequential evaluation, empty ranges,
fallible prefixes, runtime captures, receiving-module isolation, managed state
replacement, and owned-state return on both success and failure.

The creator weights steps by `index + 1`; the receiving module normally assigns
unit weight. The passed callback retains the creator's rule and sums `1+2+3`.

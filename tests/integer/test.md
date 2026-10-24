# Ordinary arithmetic across integer widths

The same arithmetic methods handle int8, int32, int64, uint8 and uint32 through
an `Integer` predicate and a shared input type. Each width checks actual sums,
differences, products, quotients, ordering and wraparound at its limits.

Mixed widths require conversion. Inclusive
comparisons compose strict comparison and equality, including floating NaN cases.
No test changes the meaning of an arithmetic operation.

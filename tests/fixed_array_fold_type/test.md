# Fold keeps one accumulator representation

A callback returning float64 cannot replace an int64 seed. The source fold does not
insert promotion or change the accumulator type halfway through a traversal.

# Finalizers return nothing

A finalizer cannot produce a result to be silently discarded. The explicit
captured callback must return `nothing`; returning its payload is rejected.

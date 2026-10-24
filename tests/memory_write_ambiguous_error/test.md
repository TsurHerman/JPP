# A refined error cannot recover an ambiguous nesting layer

The buffer element is `error{Same}!(error{Same}!int64)`. Its initializer returns
the complete declared type, so storing an inner error as data is valid. A later
ordinary call refines `read` into its native error identity. Both nesting layers
accept `Same`, so reconstructing that value for `write` cannot identify its
original layer. Reject this write instead of silently changing the stored value
from outer success with an inner error to an outer error.

Complete values and disjoint nested error identities remain supported. Retaining
error-layer provenance through general dispatch is separate language work.

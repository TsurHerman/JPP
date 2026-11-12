# Ordinary values, explicit references, and callable captures

Source records and tuple-backed storage are immutable values. `map` returns new
value fields while leaving its input usable. Explicit managed references keep
their identity when stored in either result. Returned callables own their captures;
two aliases of a stateful callable observe the same explicitly referenced state.
The creating frame may return before either collection or callable is used.

A native fixture provides one reference and an instrumented allocator. The source
exercise checks exactly-once destruction after the final owner and cleanup on an
error return. A second root supplies a different source storage representation to
the same Collection algorithms, proving that traversal belongs to the protocol.

Existing `managed_*`, `scoped_*`, and binding-rejection cases additionally enforce
opaque reference fields, static-storage restrictions, lease escape checks, and
immutable bindings. This is automatic shared ownership, not a uniqueness checker.

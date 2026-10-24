# Buffer construction failures and bounded traversal

`Base.Memory.buffer` validates negative sizes before allocating, invokes its
initializer once per element in increasing zero-based order, and publishes a
buffer only after complete initialization. A failing native allocator separately
forces payload allocation failure and managed-header allocation failure. Managed
elements make successful-prefix cleanup observable on both initializer failure
and header failure, in reverse initialization order. Every failure frees its
owned allocations.

Empty construction does not invoke its initializer. A runtime size of 10,000
checks bounded-stack initialization and both endpoint values. The allocator
verifies payload/header cleanup after source scopes exit. A source record with
buffer-like fields does not satisfy the authentic `Buffer` predicate. A native
type with the exact fields and element metadata also fails that predicate.

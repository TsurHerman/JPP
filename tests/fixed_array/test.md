# Immutable source storage and generic traversal

`Base.FixedArray` constructs homogeneous source records and positional tuples.
`Base.Collection` traverses them through the ordinary `items`/`fromItems` protocol.
The case checks a runtime closure capture, result element inference, unequal
input element types in zipWith, zero-based indexing, and rectangular transpose.
An effect trace proves constructor evaluation and each traversal run once in
source/index order. Fold is left-to-right and preserves its seed type; its empty
case runs no callback. FlatMap concatenates source storage and preserves effects
even when each returned row is empty. Transpose preserves zero dimensions.

Map, zipWith, and flatMap require nonempty inputs; no callback runs on a fabricated
element to discover its result. Empty storage has an explicit element witness:
`vector(; T = int64)`. All returned arrays own their values, and explicit reference
fields retain their shared identity. Existing inputs remain usable.

The compiler specializes traversal by tuple shape. Runtime indexing scans the
tuple; bounded runtime-sized traversal and copy/reuse optimization are separate
work. Native leaves only inspect type metadata and report bounds failure.

# A small native fixed-array adapter

`Base.FixedArray` traverses homogeneous Zig arrays through explicit callbacks.
The case checks a runtime closure capture, result element inference, unequal
input element types in zipWith, zero-based indexing, and rectangular transpose.
An effect trace proves constructor evaluation and each traversal run once in
source/index order. Fold is left-to-right and preserves its seed type; its empty
case runs no callback. FlatMap concatenates fixed arrays and preserves effects
even when each returned row is empty. Transpose preserves zero dimensions.

This adapter makes no choice about jpp's eventual collection/ownership model.
Map, zipWith, and flatMap require nonempty inputs so inference inspects actual
element application expressions. All returned arrays own their values; references
inside elements retain the semantics of their native representation.

# Public policy does not replace storage invariants

This caller overrides integer addition/subtraction, public buffer `length`, and
public `tryFoldRange`. Direct calls select all four overrides. Buffer
initialization, source rollback/finalization, view extents, index offsets and
replacement still use Memory's lexical private primitives.

The case stores plain integers with the ordinary default allocator. The buffer
is released before the final checks, exercising reverse cleanup with an
otherwise incompatible subtraction override. Invalid view ranges and negative
sizes retain their finite errors.

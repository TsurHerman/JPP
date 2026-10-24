# Always-failing initializers still need the declared success type

A pure error-set callback cannot initialize `int64` elements. This initial
constructor contract requires exactly the element type or a finite error union
whose success payload is exactly that type; error-set elements themselves remain
valid when the declared element type matches.

# Indices are positional

`a[i, j]` lowers to the positional call `[](a, i, j)`. The ratified surface
does not include a named section inside brackets, so `a[i; axis = 1]` is a
frontend error. The explicit call `[](a, i; axis = 1)` remains an ordinary
call with ordinary named arguments.

# A trailing do needs a written call

`F(args) do x { ... }` inserts its callback as the first input of a written
call. An index is postfix spelling whose first input is its receiver, so
`a[i] do x { ... }` is rejected instead of displacing the receiver. Write the
explicit call `[](a, i) do x { ... }` to pass a callback.

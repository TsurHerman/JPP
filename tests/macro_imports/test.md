# A macro's exported interface retains its declaration home

A directly defined source macro travels through a folder facade and an explicit
reexport. Expansion invokes its private `@name` implementation in the declaring
module's lexical context.
The caller's competing `selectedCode` implementation affects runtime calls,
but cannot change the syntax already produced by the provider's handler.

A separate mutual-import unit shares an exported macro. Both cycle members
and a caller entering through the nondeclaring member can expand it.

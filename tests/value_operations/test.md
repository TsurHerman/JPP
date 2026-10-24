# Explicit runtime values

`Base.Value.runtimeValue` materializes a static scalar as ordinary runtime data
without changing its type or value. A module-level `int32` retains its width,
but its result no longer supplies a static pack field. Repeated materialization
and Boolean data have the same contract.

A negative module constant passes through a runtime Boolean branch without
trying to evaluate the untaken unsigned conversion at compile time.
`nothingValue()` provides the native `nothing` value.

The shared `Base.Reflection.RuntimeType` predicate accepts ordinary integer and
nothing types, declines type values, and works as a source `where` gate on an
explicit type argument.

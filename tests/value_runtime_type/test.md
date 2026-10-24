# Materialization cannot turn a type into runtime data

`runtimeValue` accepts runtime-representable values. A type remains a compile-time
value; asking to materialize `int32` itself must report this boundary rather than
silently returning another static type value.

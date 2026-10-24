# Materialization does not choose an integer representation

A native `comptime_int` constant has no chosen runtime width. `runtimeValue`
rejects it with its domain diagnostic instead of silently promoting it. A typed
`int32` module constant is accepted by the positive `value_operations` case.

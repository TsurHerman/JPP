# Writes preserve the buffer element type

Writing a `float64` into an `int64` buffer is rejected. Storage mutation does not
implicitly promote or reinterpret its input.

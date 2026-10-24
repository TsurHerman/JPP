# FlatMap requires a fixed-array result

Each callback application must supply a statically shaped row for concatenation.
A scalar result is rejected rather than implicitly lifted to a singleton.

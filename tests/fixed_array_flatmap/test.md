# FlatMap requires a storage-provider result

Each callback application must supply a statically shaped row for concatenation.
A scalar result has no `items` implementation and is rejected rather than
implicitly lifted to a singleton.

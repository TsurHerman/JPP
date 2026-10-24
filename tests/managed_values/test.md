# Automatic shared ownership across source values

Native allocation creates an authenticated managed handle. Source parameters
borrow, materialized local values own, and returned values keep their storage
alive independently of the creator. A returned view record and a returned
closure both remain usable after their creating function has exited.

The case checks alias bindings, repeated fields, nested projection, returned
parameters, discarded results, reverse cleanup order, and native alias versus
fresh-result ownership. Fixed-array map, zipWith, flatMap, transpose, element
access, tuple tail, and empty/nonempty folds preserve their ownership contracts.
The allocating native leaf infers its transfer-marker return; its source wrapper
has an ordinary `::Handle` return annotation.
Error unions and tagged unions retain only active payloads. A resource scope
releases its managed acquisition while transferring an independent body result.

Native finalizer counters and the debug allocator verify that each allocation
is finalized exactly once after the source consumer returns. Raw native stores,
cycles, threads, and exclusive mutation are outside this shared-ownership model.

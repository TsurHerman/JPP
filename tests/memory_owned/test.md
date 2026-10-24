# Typed storage owns its elements

`Base.Memory` buffers contain managed values, records with managed fields, and
closures with managed captures. Their source bindings follow the same ownership
rules as ordinary values. Tests use the public buffer/view/read/write interface.

The case promises:

- Replacing an element releases the old value, and self replacement preserves it.
- A read is independently owned: it survives replacement and may outlive its buffer.
- Returned views and closures retain the backing allocation. Views deliberately
  share mutation, and retain the whole allocation even when their extent is smaller.
- Stored records and callable values retain and release their managed children,
  including repeated references to the same payload.
- Initialization stops at its first finite error, releases only the initialized
  prefix in reverse order, and does not call later indices. First, middle and final
  index failures are checked. A later source error releases a fully built buffer.
- Explicitly typed empty storage invokes no initializer. View ranges are checked
  against the view's logical extent, including negative and overflowing ranges.
- Caller dispatch selects the default allocator; an explicit alternate allocator
  bypasses that policy. Both allocators remain valid through returned views and
  report no leaks after all source exercise methods return.

The native fixture only creates counted managed elements, supplies debug
allocators, and observes lifecycle events. It does not balance source references.
Allocation failure injection and error-valued element data are separate cases.

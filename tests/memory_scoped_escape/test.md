# Owned buffers do not erase scoped borrow lifetimes

A buffer containing a scoped borrowed value cannot escape that resource scope.
The region check follows the managed owner's native slice element type; allocating
new backing storage does not extend the lifetime of borrowed elements.

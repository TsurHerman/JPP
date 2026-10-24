# Finalizers cannot hide scoped borrows

The managed payload is an independent integer. Only the finalizer closure
captures the closing scoped borrow. Erasing the finalizer representation must
not hide that dependency; creation rejects scoped captures before allocating.

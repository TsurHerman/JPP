# Scoped resource rejection: closure escape

A returned closure capturing the current scoped borrow must be rejected even before the closure is invoked.

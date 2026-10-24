# Scoped resource rejection: nested escape

A scoped borrow hidden in nested record and tuple fields still depends on the closing region and must be rejected.

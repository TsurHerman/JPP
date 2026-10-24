# Scoped resource rejection: escape

The callback returns its current scoped borrow directly. Cleanup closes that region, so the result must be rejected.

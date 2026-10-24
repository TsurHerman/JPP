# Scoped resource rejection: error escape

The successful payload of an error union cannot carry the current scoped borrow beyond cleanup. An error union is not an escape hatch.

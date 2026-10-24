# Runtime Boolean coverage includes false

A bool-returning ground can supply either Boolean case, even when its current
implementation returns true. Supplying only a true method must fail compilation;
the finite bridge cannot assume or invent a false implementation.

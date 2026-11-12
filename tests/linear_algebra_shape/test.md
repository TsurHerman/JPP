# Contraction requires equal fixed lengths

The two operand shapes are known from their source tuple types. The contraction
must reject lengths two and three at compilation before any numeric callback
can execute; it must not truncate either vector.

# A whole rest pack is not one fixed guard coordinate

This guard asks whether a variadic pack contains any levels. Its applicability
depends on the whole pack's shape, rather than one fixed argument coordinate.
The frontend rejects it explicitly; ordinary varargs calls inside a unary
predicate are supported by the log_labels example.

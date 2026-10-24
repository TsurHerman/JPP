# No implicit standard syntax

A source file with no imports and no binary declaration cannot write `1 + 2`.
The presence of bundled `Base.Arithmetic` does not make its syntax visible.
The frontend rejects the infix spelling before checking method availability.

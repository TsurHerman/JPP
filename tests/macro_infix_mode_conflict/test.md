# Operand mode is part of an infix word's public syntax

Both providers declare `selectField` with precedence 40 and left association.
One preserves its right operand as a name, while the other parses an expression.
Importing both exposes incompatible syntax even though their precedence and
association agree, so header resolution rejects the conflict.

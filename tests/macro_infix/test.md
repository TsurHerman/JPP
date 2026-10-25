# Literal selector mode belongs to any declared infix word

An ordinary provider combines `@defineInfix(selectField, 40, left, name)` with
a direct `@selectField(receiver, field)` definition that constructs a projection.
Its importer receives both
through the exported `selectField` word, without importing `Base.Member`.

The right operand remains a name or numeric selector, even when a local binding
has the same name. Left-associated chains select nested fields. This behavior
comes from declared operand mode and the source handler, not a special rule
for the dot symbol.

Name operand mode permits left or nonassociative declarations. Right
association is rejected by the companion `macro_name_right` case because the
right operand must remain a single selector.

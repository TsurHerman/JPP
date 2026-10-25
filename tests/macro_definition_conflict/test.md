# Explicit and direct registrations cannot choose different handlers

The header maps `identity` to `explicitSyntax`, then a direct definition maps
it to its own `@identity` handler. Both are individually valid forms, but their
competing registrations conflict even when neither macro is invoked.

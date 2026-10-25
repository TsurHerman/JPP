# Punctuation uses the same direct macro definition form

An independent provider defines `@.` and `@+` directly and exports their
declared infix forms. Dot constructs projection; plus constructs a pair.
Both handlers also support explicit `@.(...)` and `@+(...)` invocation.
Neither punctuation spelling requires a compiler-owned expansion handler.

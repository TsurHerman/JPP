# Indexing needs its word declared

Bracket syntax is always parseable, but `a[i]` is a call of the word `[]`
and follows the lexical declaration rule of every call. This module neither
defines nor imports `[]`, so even its unused body is rejected. There is no
built-in indexing to fall back on.

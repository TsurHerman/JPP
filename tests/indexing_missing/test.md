# No privileged fallback

`Base.FixedArray` implements `[]` for its own storage only. Indexing a bare
tuple finds the word declared but no applicable method, and fails like any
other unmatched call. The runtime adds no array operation behind the syntax.

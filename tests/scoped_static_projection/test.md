# Static borrows remain opaque in unused bodies

A native fixture supplies a statically known branded value. Ordinary source
cannot extract its `.value` through a static member path, even when the body
containing that path is never called. Lexical validation checks this boundary.

# Generated bindings are fresh and capture is explicit

The macro builds a block containing a fresh local binding and an ordinary call
that uses its value twice. Separate expansions must not collide with one
another or the caller's `temporary` binding. Effectful initializers execute
once, despite appearing in both call arguments after binding.

`syntaxCapture(expression, "combine")` explicitly selects the call-site name.
The caller binds `combine` to a local callable, which takes precedence over a
same-spelled module word. Fresh-name construction itself captures no names.

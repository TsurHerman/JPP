# Syntax does not manufacture a word implementation

A binary-word declaration permits parsing `1 join 2` as a call. It supplies no
method, imported value or required-word declaration. Normal lexical checking
still rejects the undeclared call.

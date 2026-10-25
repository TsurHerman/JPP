# Nested definitions cannot enter the module's macro interface

A direct macro definition inside an ordinary method block is not a top-level
declaration. Interface discovery rejects it instead of registering a macro
that appears to be local to an executable body.

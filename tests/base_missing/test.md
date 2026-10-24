# base_missing

A source-tree `Base.jpp` replaces the library root and exports a declaration
of `+` without implementing it. It declares the word's binary syntax explicitly,
so the application's `using Base` imports that syntax along with the requirement.
The call is lexically valid, but dispatch must reject it with no matching
method. Neither bundled arithmetic nor a hidden compiler implementation may
fill the missing definition.

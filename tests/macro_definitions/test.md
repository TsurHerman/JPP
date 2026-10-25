# Direct macro definitions use ordinary method signatures

`@name(inputs) = body` defines a source macro directly. Interface discovery
finds these definitions after ordinary methods and after `main`, so earlier
bodies can invoke them. Exporting the word carries the registration to users.
An ordinary `same` method and an `@same` handler retain separate identities.

Two fixed-arity definitions overload through ordinary dispatch, while a rest
definition forwards empty and nonempty syntax packs. The explicit
`@macro(name, handler)` header form remains available for a separate handler.
A direct signature also supplies a type-valued return annotation and a `where`
condition over its input type using a private predicate.
An ordinary method's `where` expression invokes an imported macro. Interface
discovery must recognize its signature position and avoid registering that
invocation as another definition merely because the method's `=` follows it.
A direct macro definition's own final `where` condition also invokes a macro.
An ordinary method's `do` signature continues across a newline before its opening
brace; the following direct definition must still enter the module interface.

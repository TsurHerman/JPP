# equality_scope

Equality gates receive caller-first context plus the declaring module's imports, just like predicate gates. A caller need not repeat a library's internal imports.

The module explicitly declares `==` syntax for its legacy type-equality guard.
That declaration imports no equality implementation or unrelated Base methods.

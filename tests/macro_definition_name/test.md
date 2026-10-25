# Direct definitions validate their macro names

The direct definition shape does not make reserved `=` a valid macro name.
Interface discovery rejects `@=(...) = ...` using the macro-name diagnostic.

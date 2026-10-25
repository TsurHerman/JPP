# Explicit macro mappings require a local handler even when unused

The explicit `@macro(name, handler)` mapping names no local ordinary handler
definition. Validation rejects the declaration even though no body invokes the
macro. An uncalled registration cannot postpone its missing-handler error;
an import or export-only requirement would not supply the required definition.

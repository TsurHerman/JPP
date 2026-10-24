# Macro declarations require a lexical handler even when unused

The macro registration names a handler that is neither defined nor imported.
Header validation rejects the declaration even though no body invokes the
macro. An uncalled registration cannot postpone its missing-handler error.

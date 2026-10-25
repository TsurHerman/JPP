# Explicit registration remains a header declaration

Unlike direct method definitions, `@macro(name, handler)` configures the module
header. Placing it after an ordinary definition is rejected; direct definitions
may appear there because interface discovery recognizes their full signatures.

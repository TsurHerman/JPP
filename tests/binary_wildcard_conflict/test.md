# A wildcard import exposes every sibling's public syntax

Two sibling providers export `%%` with different precedences. Importing their
wildcard aggregate makes both declarations visible in the main module, so the
frontend rejects the conflict even though the body does not use the word.

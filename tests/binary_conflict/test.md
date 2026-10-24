# One spelling has one grouping rule

A declaration of `+` at precedence 11 conflicts with its standard declaration
at precedence 10. The frontend rejects conflicting metadata, including an
attempt to replace a standard declaration.

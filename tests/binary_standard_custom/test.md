# A familiar symbol has no privileged parsing rule

An independent provider declares `+` at precedence 30 with right association,
and `*` at precedence 20. Its exported syntax travels through a reexport, so
`1 + 2 * 3` groups as `(1 + 2) * 3` and `1 + 2 + 3` groups right.
The methods encode their input order to make the parsed tree observable.

The bundled `Base.Arithmetic` exists in this module graph but is not imported.
Importing `Base.Test` and `Base.Equality` introduces no arithmetic syntax and
does not conflict. A separate root defines `+` without a syntax declaration
and can still use it in prefix form and as a callback.

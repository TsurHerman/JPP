# A narrow import does not forward private dependency syntax

`Base.Equality` imports `Base.Boolean` for its implementation but exports only
`==` and `isOneOf`. Its users receive equality syntax, not `||` syntax. The
frontend rejects this attempt to use a private dependency's binary word.

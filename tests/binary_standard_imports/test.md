# Standard syntax belongs to its ordinary library words

Separate root contexts import `Base`, or only the owning Arithmetic, Boolean,
Comparison and Equality leaves. Their exported operators acquire infix syntax
with the established precedence and left associativity. `Base.Test` supplies
assertions without supplying any operator syntax.

A narrow bridge exports only `+` from `Base.Arithmetic`; reexporting the word
carries its declaration. Equality's `isOneOf` still executes its own Boolean
body using the syntax visible in its declaration home.
